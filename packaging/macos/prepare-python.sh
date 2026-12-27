#!/bin/bash
# 功能描述：准备一份可重定位的 macOS Python 运行时（python-build-standalone install_only），
#           缓存到 packaging/macos/.cache/，供 Xcode 构建阶段与打包脚本共用。
# 实现细节：按 ARCH 下载对应架构的压缩包，用官方 SHA256SUMS 校验后解压；
#           标准输出只打印运行时目录（.../python），日志打到 stderr，方便调用方捕获路径。
# 注意事项：
#   - 内置 Python 为单架构（arm64 或 x86_64），不支持 universal2。
#   - 只下载一次；升级版本时改 PYTHON_VERSION / PBS_RELEASE 即可。
# 创建日期：2026-12-27
# 修改日期：2026-12-27
# 修改内容：新增 Python 运行时准备脚本

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ARCH="${1:-${ARCH:-$(uname -m)}}"
PYTHON_VERSION="${PYTHON_VERSION:-3.12.16}"
PBS_RELEASE="${PBS_RELEASE:-20261215}"
CACHE_DIR="${CACHE_DIR:-$ROOT/packaging/macos/.cache}"

log() { echo "→ $*" >&2; }
fail() { echo "✗ $*" >&2; exit 1; }

case "$ARCH" in
    arm64|x86_64) ;;
    *) fail "不支持的 ARCH：$ARCH（可选 arm64 / x86_64）" ;;
esac

PY_TAG="cpython-${PYTHON_VERSION}+${PBS_RELEASE}-${ARCH}-apple-darwin-install_only"
PY_TARBALL="$CACHE_DIR/${PY_TAG}.tar.gz"
PY_SUMS="$CACHE_DIR/SHA256SUMS"
PY_DEST="$CACHE_DIR/python-${PYTHON_VERSION}-${ARCH}"

mkdir -p "$CACHE_DIR"

if [ ! -f "$PY_TARBALL" ]; then
    url="https://github.com/astral-sh/python-build-standalone/releases/download/${PBS_RELEASE}/${PY_TAG}.tar.gz"
    log "下载内置 Python（${ARCH}）：$url"
    curl -fL --retry 3 "$url" -o "$PY_TARBALL.part"
    if [ ! -f "$PY_SUMS" ]; then
        curl -fsSL --retry 3 \
            "https://github.com/astral-sh/python-build-standalone/releases/download/${PBS_RELEASE}/SHA256SUMS" \
            -o "$PY_SUMS"
    fi
    expected="$(awk -v n="${PY_TAG}.tar.gz" '$2 == n { print $1 }' "$PY_SUMS")"
    [ -n "$expected" ] || { rm -f "$PY_TARBALL.part"; fail "SHA256SUMS 中未找到 ${PY_TAG}.tar.gz"; }
    actual="$(shasum -a 256 "$PY_TARBALL.part" | awk '{ print $1 }')"
    [ "$expected" = "$actual" ] || { rm -f "$PY_TARBALL.part"; fail "内置 Python 校验失败（SHA256 不匹配）"; }
    mv "$PY_TARBALL.part" "$PY_TARBALL"
fi

if [ ! -x "$PY_DEST/python/bin/python3" ]; then
    rm -rf "$PY_DEST"
    mkdir -p "$PY_DEST"
    tar -xzf "$PY_TARBALL" -C "$PY_DEST"
    log "已解压内置 Python 到缓存：$PY_DEST"
fi

[ -x "$PY_DEST/python/bin/python3" ] || fail "Python 运行时解压异常：$PY_DEST"
echo "$PY_DEST/python"
