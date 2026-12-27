#!/bin/bash
# 功能描述：构建可独立运行的 macOS 安装包（iWorks.app + DMG），并在 Release 产物上
#           完成嵌套签名、Developer ID 签名（可选公证）与 DMG 制作。
# 实现细节：xcodebuild 构建原生层（backend / frontend / 内置 Python 由 Xcode Build Phase
#           `Scripts/stage-resources.sh` 装配）→ 逐个签内置二进制再签 App → 可选公证 → 生成 DMG。
# 注意事项：
#   - 默认 ad-hoc 签名，仅本机/开发验证；对外分发需 Developer ID + 公证（见 README）。
#   - 打包后的解释器固定用 Resources/python，不再回落系统 Python 或开发机仓库。
#   - Xcode 直接构建/Archive 也会装配资源，但嵌套二进制签名与公证以本脚本为准。
# 创建日期：2026-12-27
# 修改日期：2026-12-27
# 修改内容：新增 macOS 打包脚本

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
APP_NAME="iWorks"

# ---- 可覆盖参数（环境变量） ----
ARCH="${ARCH:-$(uname -m)}"                    # arm64 | x86_64
CONFIG="${CONFIG:-Release}"
PYTHON_VERSION="${PYTHON_VERSION:-3.12.16}"    # python-build-standalone 版本
PBS_RELEASE="${PBS_RELEASE:-20261215}"         # python-build-standalone 发布号
SIGN_IDENTITY="${SIGN_IDENTITY:--}"            # "-" 为 ad-hoc；对外分发填 "Developer ID Application: ..."
NOTARY_PROFILE="${NOTARY_PROFILE:-}"           # notarytool store-credentials 保存的 profile 名
OUTPUT_DIR="${OUTPUT_DIR:-$ROOT/packaging/macos/build}"
CACHE_DIR="${CACHE_DIR:-$ROOT/packaging/macos/.cache}"

usage() {
    cat <<'EOF'
用法：packaging/macos/build-dmg.sh

环境变量（都可省略）：
  ARCH=arm64|x86_64            目标架构，默认当前机器架构
  CONFIG=Release               构建配置，默认 Release
  SIGN_IDENTITY="Developer ID Application: xxx (TEAMID)"  默认 "-"（ad-hoc）
  NOTARY_PROFILE=profile       公证凭据 profile（未设置则跳过公证）
  PYTHON_VERSION / PBS_RELEASE 内置 Python 版本与发布号
  OUTPUT_DIR=...               DMG 输出目录，默认 packaging/macos/build

示例：
  # 本机验证（ad-hoc，无需开发者账号）
  packaging/macos/build-dmg.sh

  # 对外分发（需 Developer ID Application 证书 + notarytool 凭据）
  SIGN_IDENTITY="Developer ID Application: Wayne (TEAMID)" \
  NOTARY_PROFILE=iworks-notary \
  packaging/macos/build-dmg.sh
EOF
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
    usage
    exit 0
fi

log() { echo "→ $*"; }
fail() { echo "✗ $*" >&2; exit 1; }

case "$ARCH" in
    arm64|x86_64) ;;
    *) fail "不支持的 ARCH：$ARCH（可选 arm64 / x86_64）" ;;
esac

if [ -n "$NOTARY_PROFILE" ] && [ "$SIGN_IDENTITY" = "-" ]; then
    fail "公证需要 Developer ID Application 证书：请设置 SIGN_IDENTITY"
fi

command -v xcodegen >/dev/null 2>&1 || fail "缺少 xcodegen（brew install xcodegen）"
command -v xcodebuild >/dev/null 2>&1 || fail "缺少 xcodebuild（需安装 Xcode）"

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

# ---- 1. 构建原生 App（资源由 Xcode Build Phase 装配：Scripts/stage-resources.sh） ----
log "生成 Xcode 工程"
(cd "$ROOT/apps/macos" && xcodegen generate)

DERIVED="$CACHE_DIR/DerivedData-${ARCH}"
log "构建 iWorks.app（${CONFIG} / ${ARCH}）"
xcodebuild \
    -project "$ROOT/apps/macos/iWorks.xcodeproj" \
    -scheme iWorks \
    -configuration "$CONFIG" \
    -derivedDataPath "$DERIVED" \
    -destination "generic/platform=macOS" \
    ARCHS="$ARCH" ONLY_ACTIVE_ARCH=NO \
    build

APP="$DERIVED/Build/Products/$CONFIG/${APP_NAME}.app"
[ -d "$APP" ] || fail "未找到构建产物：$APP"
RES="$APP/Contents/Resources"

# 装配完整性自检（资源来自 Build Phase；只检查文件存在与架构，不启动服务）
[ -f "$RES/backend/main.py" ] || fail "App 内缺少 backend/main.py（Stage bundled resources 阶段未执行？）"
[ -f "$RES/backend/config/default.json" ] || fail "App 内缺少 backend/config/default.json"
[ -f "$RES/frontend/index.html" ] || fail "App 内缺少 frontend/index.html"
[ -x "$RES/python/bin/python3" ] || fail "App 内缺少 python/bin/python3"
file "$RES/python/bin/python3" | grep -q "$ARCH" || fail "内置 Python 架构与目标 ${ARCH} 不一致"

# ---- 2. 签名 ----
# 先签内置 Mach-O（解释器、dylib、扩展模块），再签整个 App；
# 不能只做 --deep，公证要求嵌套二进制都带 Developer ID 与 hardened runtime。
sign_flags=(--force --sign "$SIGN_IDENTITY")
if [ "$SIGN_IDENTITY" != "-" ]; then
    sign_flags+=(--options runtime --timestamp)
fi

log "签名内置 Python 二进制"
while IFS= read -r -d '' file; do
    if file "$file" | grep -q "Mach-O"; then
        codesign "${sign_flags[@]}" "$file" >/dev/null
    fi
done < <(find "$RES/python" -type f -print0)

# 清除扩展属性，避免 Finder 信息带入签名封条
xattr -cr "$APP" 2>/dev/null || true

log "签名 ${APP_NAME}.app"
codesign "${sign_flags[@]}" \
    --entitlements "$ROOT/apps/macos/Config/iWorks.entitlements" \
    "$APP"
codesign --verify --deep --strict "$APP"

# ---- 3. 可选：公证 App（让 App 被拷出 DMG 后也能离线通过 Gatekeeper） ----
if [ -n "$NOTARY_PROFILE" ]; then
    VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
    ZIP="$OUTPUT_DIR/iWorks-${VERSION}-${ARCH}-notarize.zip"
    mkdir -p "$OUTPUT_DIR"
    log "打包 App 并提交 Apple 公证（首次可能耗时数分钟）"
    rm -f "$ZIP"
    ditto -c -k --keepParent "$APP" "$ZIP"
    notary_out="$(xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1 || true)"
    echo "$notary_out"
    grep -q "status: Accepted" <<<"$notary_out" || fail "App 公证未通过，请检查上方 notarytool 输出"
    rm -f "$ZIP"
    xcrun stapler staple "$APP"
fi

# ---- 4. 生成 DMG ----
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG="$OUTPUT_DIR/iWorks-${VERSION}-${ARCH}.dmg"
DMG_STAGE="$OUTPUT_DIR/dmg-stage-${ARCH}"

log "生成 DMG：$DMG"
mkdir -p "$OUTPUT_DIR"
rm -rf "$DMG_STAGE" "$DMG"
mkdir -p "$DMG_STAGE"
ditto "$APP" "$DMG_STAGE/${APP_NAME}.app"
ln -s /Applications "$DMG_STAGE/Applications"
hdiutil create -volname "iWorks ${VERSION}" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$DMG_STAGE"

if [ -n "$NOTARY_PROFILE" ]; then
    log "签名并公证 DMG"
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
    notary_out="$(xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1 || true)"
    echo "$notary_out"
    grep -q "status: Accepted" <<<"$notary_out" || fail "DMG 公证未通过，请检查上方 notarytool 输出"
    xcrun stapler staple "$DMG"
    spctl --assess --type open --context context:primary-signature "$DMG" || fail "DMG Gatekeeper 校验未通过"
else
    if [ "$SIGN_IDENTITY" = "-" ]; then
        echo "提示：当前为 ad-hoc 签名，仅适合本机验证；对外分发请设置 SIGN_IDENTITY 与 NOTARY_PROFILE。"
    fi
fi

echo
echo "✓ 打包完成"
echo "  应用：$APP"
echo "  安装包：$DMG"
echo "  体积：$(du -h "$DMG" | awk '{ print $1 }')"
