#!/usr/bin/env bash
# iOS 未签名 ipa 打包脚本（配合 Windows 侧 Sideloadly / AltStore 自签名安装）
#
# 只能在 macOS + Xcode 上运行；产物为未签名 ipa：
#   build/ios/ipa-unsigned/ebike-link-unsigned.ipa
#
# 用法：
#   bash build_ios_unsigned.sh
#
# 前置：
#   1. 安装 Xcode 15 及以上（App Store），首次启动同意协议并安装附加组件
#   2. 安装 Flutter SDK（建议 3.50.x 或更新稳定版，与开发环境一致），flutter 命令在 PATH 中
set -euo pipefail

cd "$(dirname "$0")"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "[错误] iOS 构建只能在 macOS 上执行，当前系统：$(uname -s)" >&2
  exit 1
fi

if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "[错误] 未找到 Xcode，请先从 App Store 安装 Xcode 15 及以上" >&2
  exit 1
fi

if ! command -v flutter >/dev/null 2>&1; then
  echo "[错误] 未找到 flutter 命令，请把 Flutter SDK 的 bin 目录加入 PATH" >&2
  exit 1
fi

echo "==> Xcode 版本"
xcodebuild -version

echo "==> flutter pub get"
flutter pub get

echo "==> flutter build ios --release --no-codesign"
flutter build ios --release --no-codesign

APP="build/ios/iphoneos/Runner.app"
if [ ! -d "$APP" ]; then
  echo "[错误] 未找到构建产物：$APP" >&2
  exit 1
fi

OUT="build/ios/ipa-unsigned"
IPA="$OUT/ebike-link-unsigned.ipa"
rm -rf "$OUT"
mkdir -p "$OUT/Payload"
cp -R "$APP" "$OUT/Payload/Runner.app"
(cd "$OUT" && zip -qry "$(basename "$IPA")" Payload)
rm -rf "$OUT/Payload"

echo
echo "构建完成：$IPA"
echo "把它传回 Windows，用 Sideloadly 登录 Apple ID 签名并连接 iPhone 安装（免费签名 7 天有效）。"
