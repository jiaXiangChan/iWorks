#!/bin/bash
# XcodeGen postGenCommand：工程生成后自检。
# 这些键一旦被改错，表现是「App 能开但什么都连不上」，比编译错误更难查，所以宁可在这里硬失败。
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "✗ $1" >&2; exit 1; }

# ---- 必需文件 ----
[ -f Config/Shared.xcconfig ] || fail "缺少 Config/Shared.xcconfig"
[ -f Config/iWorks.entitlements ] || fail "缺少 Config/iWorks.entitlements"
[ -f iWorks/iWorksApp.swift ] || fail "缺少 App 入口 iWorks/iWorksApp.swift"
[ -f iWorks/Resources/Info.plist ] || fail "Info.plist 未生成（检查 project.yml 的 info 段）"

# ---- 标识 ----
grep -q 'PRODUCT_BUNDLE_IDENTIFIER' Config/Shared.xcconfig || fail "Shared.xcconfig 未定义 PRODUCT_BUNDLE_IDENTIFIER"

# ---- 沙盒必须关闭 ----
# 需直读用户任意路径下的 Obsidian Vault，且 Python 子进程要继承访问权
# 注意：键名自带点号，plutil -extract 会把点当 keypath 分隔符，必须用 PlistBuddy（冒号分隔）
SANDBOX=$(/usr/libexec/PlistBuddy -c "Print :com.apple.security.app-sandbox" Config/iWorks.entitlements 2>/dev/null || echo missing)
[ "$SANDBOX" = "false" ] || fail "entitlements 里沙盒必须为 false（当前：${SANDBOX}）"

# ---- 本地网络必须放行 ----
# URLSession 连 http://127.0.0.1 时，缺这个键会静默失败
ATS=$(/usr/libexec/PlistBuddy -c "Print :NSAppTransportSecurity:NSAllowsLocalNetworking" iWorks/Resources/Info.plist 2>/dev/null || echo missing)
[ "$ATS" = "true" ] || fail "Info.plist 未放行本地网络 NSAllowsLocalNetworking（当前：${ATS}）"

# ---- 菜单栏常驻 ----
# 缺 LSUIElement 会在 Dock 里多出一个图标，且关闭窗口行为与 PRD TRAY-008 不一致
LSUI=$(/usr/libexec/PlistBuddy -c "Print :LSUIElement" iWorks/Resources/Info.plist 2>/dev/null || echo missing)
[ "$LSUI" = "true" ] || fail "Info.plist 未设置 LSUIElement = true（当前：${LSUI}）"

echo "✓ iWorks 工程已生成：iWorks.xcodeproj"
