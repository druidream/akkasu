#!/bin/zsh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
swift build -c release --product Akkasu
BIN="$ROOT/.build/release/Akkasu"
APP="$ROOT/.build/Akkasu.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Akkasu"
cp "$ROOT/Akkasu/App/Info.plist" "$APP/Contents/Info.plist"
echo "Built $APP"
