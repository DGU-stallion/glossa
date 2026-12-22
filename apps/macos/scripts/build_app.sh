#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/Glossa.app"
LEGACY_APP_DIR="$DIST_DIR/ChunklyStage0.app"
NO_LAUNCH="${1:-}"

cd "$ROOT_DIR"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/Glossa"

# 先退出旧版及当前正在运行的实例，再替换 bundle，避免启动到缓存的旧进程。
pkill -x Glossa 2>/dev/null || true
pkill -x ChunklyStage0 2>/dev/null || true
sleep 0.3

rm -rf "$LEGACY_APP_DIR" "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/Glossa"
cp "$ROOT_DIR/Info.plist" "$APP_DIR/Contents/Info.plist"
if [[ -f "$ROOT_DIR/assets/Glossa.icns" ]]; then
    cp "$ROOT_DIR/assets/Glossa.icns" "$APP_DIR/Contents/Resources/Glossa.icns"
else
    echo "Error: missing app icon at $ROOT_DIR/assets/Glossa.icns" >&2
    exit 1
fi
chmod +x "$APP_DIR/Contents/MacOS/Glossa"

# 本地开发先做 ad-hoc 签名；公开分发时需替换为 Developer ID + 公证，防止 TCC 权限失效。
codesign --force --deep --sign - "$APP_DIR"

echo "Built app bundle at: $APP_DIR"

if [[ "$NO_LAUNCH" != "--no-launch" ]]; then
    open "$APP_DIR"
    echo "Launched: $APP_DIR"
fi
