#!/usr/bin/env bash
# Inkleaf 一键脚本（在 Mac 上运行）
# 用法：./init.sh [run|build|test|open|generate|index|index-check]   默认 run
# 可选：SIM_UDID=<模拟器UDID> ./init.sh run
set -eo pipefail
cd "$(dirname "$0")"

CMD="${1:-run}"
case "$CMD" in
  index)
    python3 scripts/generate_codebase_index.py
    exit $? ;;
  index-check)
    python3 scripts/generate_codebase_index.py --check
    exit $? ;;
esac

PROJECT="Inkleaf.xcodeproj"
SCHEME="Inkleaf"
DERIVED="build/DerivedData"
BUNDLE_ID="com.example.inkleaf"

die() { echo "错误：$*" >&2; exit 1; }

if [ "$(uname)" != "Darwin" ]; then
  die "需要在 macOS 上运行（当前系统：$(uname)）"
fi

DEV_DIR="$(xcode-select -p 2>/dev/null)" || DEV_DIR=""
case "$DEV_DIR" in
  *CommandLineTools*)
    die "当前开发工具是命令行工具，不是完整 Xcode。
请运行：sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
然后打开一次 Xcode 完成组件安装。" ;;
esac
if [ ! -d /Applications/Xcode.app ] && [ -z "$DEV_DIR" ]; then
  die "未找到 Xcode。请从 App Store 安装 Xcode。"
fi

if ! command -v xcodegen >/dev/null 2>&1; then
  if command -v brew >/dev/null 2>&1; then
    echo "==> 安装 XcodeGen"
    brew install xcodegen
  else
    die "未找到 xcodegen，也没有 Homebrew。请先安装 XcodeGen。"
  fi
fi

echo "==> 生成 $PROJECT"
xcodegen generate --quiet

case "$CMD" in
  generate) exit 0 ;;
  open) open "$PROJECT"; exit 0 ;;
esac

UDID="${SIM_UDID:-}"
if [ -z "$UDID" ]; then
  UDID="$(xcrun simctl list devices available | grep -E '^ +iPad' | grep -oE '[0-9A-Fa-f-]{36}' | head -n1)"
fi
if [ -z "$UDID" ]; then
  die "没有可用的 iPad 模拟器。请在 Xcode › Settings › Platforms 中安装 iOS 模拟器。"
fi
echo "==> 使用模拟器 $UDID"

if [ "$CMD" = "test" ]; then
  RESULT="$DERIVED/TestResults.xcresult"
  rm -rf "$RESULT"
  echo "==> 运行测试"
  set +e
  xcodebuild -project "$PROJECT" -scheme "$SCHEME" \
    -destination "id=$UDID" -derivedDataPath "$DERIVED" \
    -resultBundlePath "$RESULT" test
  STATUS=$?
  set -e
  echo
  echo "==> 测试结果明细"
  if command -v xcrun >/dev/null 2>&1 && [ -d "$RESULT" ]; then
    xcrun xcresulttool get test-results tests --path "$RESULT" --compact 2>/dev/null \
      | grep -oE '"name" : "[^"]+"|"result" : "[^"]+"' \
      | paste - - \
      | sed -E 's/"name" : "([^"]+)",?\s*"result" : "([^"]+)"/\2  \1/' \
      || echo "（无法解析结果明细）"
  fi
  [ -d "$RESULT" ] && echo "完整报告：$RESULT（可用 Xcode 打开）"
  [ "$STATUS" -eq 0 ] && echo "TEST OK" || echo "TEST FAILED（退出码 $STATUS）"
  exit "$STATUS"
fi

echo "==> 编译"
xcodebuild -project "$PROJECT" -scheme "$SCHEME" \
  -destination "id=$UDID" -derivedDataPath "$DERIVED" -quiet build

APP="$DERIVED/Build/Products/Debug-iphonesimulator/Inkleaf.app"
[ -d "$APP" ] || die "未找到编译产物 $APP"
xcrun simctl boot "$UDID" 2>/dev/null || true
open "$DEV_DIR/Applications/Simulator.app" --args -CurrentDeviceUDID "$UDID" 2>/dev/null \
  || open "$DEV_DIR/Applications/Simulator.app" 2>/dev/null || true
xcrun simctl install "$UDID" "$APP"
xcrun simctl launch "$UDID" "$BUNDLE_ID"
sleep 1
# 把 Simulator 切到前台，避免被 Xcode 窗口挡住
osascript -e 'tell application "Simulator" to activate' >/dev/null 2>&1 || true
echo "RUN OK"
