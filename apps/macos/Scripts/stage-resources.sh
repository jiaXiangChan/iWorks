#!/bin/bash
# 功能描述：Xcode Build Phase —— 把 backend / frontend / 内置 Python 装进当前构建的 iWorks.app，
#           让 Xcode 直接构建（Debug / Release / Archive）出来的 App 都是自包含的。
# 实现细节：运行于 Xcode 的 postBuildScripts，写入 $TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH；
#           backend / frontend 每次增量同步，Python 运行时按版本+架构打标，命中缓存不重复拷贝。
# 注意事项：
#   - 必须放在代码签名之前（Xcode 的 CodeSign 在所有 Build Phase 之后执行），资源会被计入 App 封条。
#   - 内置 Python 为单架构：多架构 ARCHS 时直接失败，请用 Release.xcconfig 的 ONLY_ACTIVE_ARCH 或命令行 ARCHS 指定。
#   - 对外分发仍需 build-dmg.sh 重新逐个签名内置二进制并公证（Xcode 不会签 Resources 里的嵌套 Mach-O）。
# 创建日期：2026-12-27
# 修改日期：2026-12-27
# 修改内容：新增 Xcode 资源装配脚本

set -euo pipefail

ROOT="$(cd "${SRCROOT}/../.." && pwd)"
RES="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}"

log() { echo "→ [iWorks] $*"; }
fail() { echo "✗ [iWorks] $*" >&2; exit 1; }

[ -n "${TARGET_BUILD_DIR:-}" ] || fail "缺少 TARGET_BUILD_DIR，请在 Xcode Build Phase 中运行"
[ -n "${UNLOCALIZED_RESOURCES_FOLDER_PATH:-}" ] || fail "缺少 UNLOCALIZED_RESOURCES_FOLDER_PATH"
[ -d "$RES" ] || mkdir -p "$RES"

# ---- 解析目标架构 ----
ARCH="${IWORKS_PYTHON_ARCH:-}"
if [ -z "$ARCH" ]; then
    arch_count=0
    for candidate in ${ARCHS:-}; do
        ARCH="$candidate"
        arch_count=$((arch_count + 1))
    done
    if [ "$arch_count" -gt 1 ]; then
        # Xcode 归档/构建时架构列表可能仍含多种，但 ONLY_ACTIVE_ARCH=YES 实际只产当前架构
        if [ "${ONLY_ACTIVE_ARCH:-NO}" = "YES" ] && [ -n "${NATIVE_ARCH_ACTUAL:-}" ]; then
            ARCH="$NATIVE_ARCH_ACTUAL"
        else
            fail "内置 Python 目前只支持单架构，当前 ARCHS=\"${ARCHS}\"；请只构建当前架构（见 Release.xcconfig 的 ONLY_ACTIVE_ARCH）"
        fi
    fi
fi
if [ -z "$ARCH" ] || [ "$ARCH" = "undefined_arch" ]; then
    ARCH="$(uname -m)"
fi
case "$ARCH" in
    arm64|x86_64) ;;
    *) fail "不支持的架构：$ARCH（可选 arm64 / x86_64）" ;;
esac

log "装配资源到 ${RES}（${CONFIGURATION:-Debug} / ${ARCH}）"

# ---- backend：零三方依赖，排除缓存/开发数据 ----
rm -rf "$RES/backend"
rsync -a \
    --exclude '__pycache__' --exclude '*.pyc' --exclude '.venv' \
    --exclude '/data/' --exclude '.DS_Store' \
    "$ROOT/backend/" "$RES/backend/"

# ---- frontend：静态工作台 ----
rm -rf "$RES/frontend"
rsync -a --exclude '.DS_Store' --exclude '.gitkeep' "$ROOT/frontend/" "$RES/frontend/"

# ---- Python 运行时：版本/架构一致时复用上次装配结果 ----
PYTHON_VERSION="${PYTHON_VERSION:-3.12.16}"
STAMP_FILE="$RES/.iworks-python-stamp"
STAMP_VALUE="${PYTHON_VERSION}-${ARCH}"
if [ ! -f "$STAMP_FILE" ] || [ "$(cat "$STAMP_FILE" 2>/dev/null || true)" != "$STAMP_VALUE" ]; then
    PY_SOURCE="$(bash "$ROOT/packaging/macos/prepare-python.sh" "$ARCH")"
    [ -x "$PY_SOURCE/bin/python3" ] || fail "内置 Python 不可用：$PY_SOURCE"
    rm -rf "$RES/python"
    rsync -a "$PY_SOURCE/" "$RES/python/"

    # 精简运行时：后端只用标准库，去掉测试/图形库/头文件/文档/pip
    PY_MINOR="${PYTHON_VERSION%.*}"
    rm -rf \
        "$RES/python/include" \
        "$RES/python/share" \
        "$RES/python/lib/python${PY_MINOR}/test" \
        "$RES/python/lib/python${PY_MINOR}/idlelib" \
        "$RES/python/lib/python${PY_MINOR}/tkinter" \
        "$RES/python/lib/python${PY_MINOR}/turtledemo" \
        "$RES/python/lib/python${PY_MINOR}/ensurepip" \
        "$RES/python/lib/python${PY_MINOR}/lib2to3" \
        "$RES/python/lib/python${PY_MINOR}/site-packages/pip" \
        "$RES/python/lib/python${PY_MINOR}/site-packages/pip-"*.dist-info \
        "$RES/python/bin/pip"* "$RES/python/bin/idle3"* "$RES/python/bin/2to3"* "$RES/python/bin/pydoc3"*

    printf '%s' "$STAMP_VALUE" > "$STAMP_FILE"
else
    log "复用已装配的 Python 运行时（${STAMP_VALUE}）"
fi

# ---- 装配完整性检查 ----
[ -f "$RES/backend/main.py" ] || fail "缺少 backend/main.py"
[ -f "$RES/backend/config/default.json" ] || fail "缺少 backend/config/default.json"
[ -f "$RES/frontend/index.html" ] || fail "缺少 frontend/index.html"
[ -x "$RES/python/bin/python3" ] || fail "缺少 python/bin/python3"
file "$RES/python/bin/python3" | grep -q "$ARCH" || fail "内置 Python 架构与目标 ${ARCH} 不一致"

log "资源装配完成"
