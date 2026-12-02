#!/usr/bin/env bash
# Inkleaf 一键脚本（需在装有 Xcode 的 Mac 上运行）
# 用法：
#   ./init.sh            同 run：生成工程 → 编译 → 在 iPad 模拟器中启动
#   ./init.sh generate   只用 XcodeGen 生成 Inkleaf.xcodeproj
#   ./init.sh build      生成并编译（iPad 模拟器）
#   ./init.sh test       生成并运行单元测试 + UI 测试
#   ./init.sh open       生成并用 Xcode 打开工程（真机运行请在 Xcode 中选 Team 后点 Run）
# 可选环境变量：SIM_UDID=<模拟器 UDID> 指定使用的 iPad 模拟器
set -euo pipefail
cd "$(dirname "$0")"

CMD="${1:-run}"
SCHEME="Inkleaf"
PROJECT="Inkleaf.xcodeproj"
DERIVED="build/DerivedData"
BUNDLE_ID="com.example.inkleaf"

die() { echo "错误：$*" >&2; exit 1; }

[[ "$(uname)" == "Darwin" ]] || die "需要在 macOS 上运行（当前系统：$(uname)）。"
DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
if ! xcrun --find simctl >/dev/null 2>&1 || [[ "$DEV_DIR" == *CommandLineTools* ]]; then
  if [[ -d /Applications/Xcode.app ]]; then
    die "当前开发工具指向「$DEV_DIR」（只是命令行工具，不含模拟器）。
请运行：sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
然后打开一次 Xcode 完成首次安装组件，再重新运行 ./init.sh"
  else
    die "未找到完整的 Xcode（当前开发工具：${DEV_DIR:-无}）。请从 App Store 安装 Xcode，打开一次完成组件安装，
再运行：sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
  fi
fi

ensure_xcodegen() {
  if ! command -v xcodegen >/dev/null; then
    command -v brew >/dev/null || die "未找到 xcodegen，也没有 Homebrew。请先安装 Homebrew，或手动安装 XcodeGen。"
    echo "==> 安装 XcodeGen（brew install xcodegen）"
    brew install xcodegen
  fi
}

generate() {
  ensure_xcodegen
  echo "==> 生成 $PROJECT"
  xcodegen generate --quiet
}

pick_simulator() {
  if [[ -n "${SIM_UDID:-}" ]]; then echo "$SIM_UDID"; return; fi
  local udid
  udid="$(xcrun simctl list devices available | grep -E '^\s+iPad' | head -n1 | sed -E 's/.*\(([0-9A-Fa-f-]{36})\).*/\1/' || true)"
  [[ -n "$udid" ]] || die "没有可用的 iPad 模拟器。请在 Xcode › Settings › Platforms 中安装 iOS 模拟器。"
  echo "$udid"
}

build() {
  local udid="$1"
  echo "==> 编译（模拟器 $udid）"
  xcodebuild -project "$PROJECT" -scheme "$SCHEME" \
    -destination "id=$udid" -derivedDataPath "$DERIVED" \
    -quiet build
}

case "$CMD" in
  generate)
    generate ;;
  build)
    generate; build "$(pick_simulator)"; echo "BUILD OK" ;;
  test)
    generate
    UDID="$(pick_simulator)"
    echo "==> 运行测试（模拟器 $UDID）"
    xcodebuild -project "$PROJECT" -scheme "$SCHEME" \
      -destination "id=$UDID" -derivedDataPath "$DERIVED" test ;;
  open)
    generate; open "$PROJECT" ;;
  run)
    generate
    UDID="$(pick_simulator)"
    build "$UDID"
    APP="$DERIVED/Build/Products/Debug-iphonesimulator/Inkleaf.app"
    [[ -d "$APP" ]] || die "未找到编译产物 $APP"
    echo "==> 启动模拟器并运行 Inkleaf"
    xcrun simctl boot "$UDID" 2>/dev/null || true
    open -a Simulator
    xcrun simctl install "$UDID" "$APP"
    xcrun simctl launch "$UDID" "$BUNDLE_ID"
    echo "RUN OK" ;;
  *)
    die "未知命令：$CMD（可用：run | generate | build | test | open）" ;;
esac
