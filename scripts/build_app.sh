#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="脆皮清理"
EXEC_NAME="CuipiCleaner"
BUILD_DIR="$ROOT_DIR/Build"
APP_BUNDLE="$BUILD_DIR/${APP_NAME}.app"

echo "==> Compiling $EXEC_NAME (release)..."
cd "$ROOT_DIR"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/$EXEC_NAME"
if [ ! -f "$BIN_PATH" ]; then
  echo "Error: binary not found at $BIN_PATH"
  exit 1
fi

echo "==> Packaging $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$EXEC_NAME"

if [ -d "$ROOT_DIR/Assets" ]; then
  cp -f "$ROOT_DIR/Assets/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/" 2>/dev/null || true
  cp -f "$ROOT_DIR/Assets/BrandLogo.png" "$APP_BUNDLE/Contents/Resources/" 2>/dev/null || true
  cp -f "$ROOT_DIR/Assets/MenuBarIcon.png" "$APP_BUNDLE/Contents/Resources/" 2>/dev/null || true
  cp -f "$ROOT_DIR/Assets/MenuBarIcon@2x.png" "$APP_BUNDLE/Contents/Resources/" 2>/dev/null || true
fi

cat > "$APP_BUNDLE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>脆皮清理</string>
    <key>CFBundleExecutable</key>
    <string>CuipiCleaner</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.cuipi.cleaner</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>脆皮清理</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSDesktopFolderUsageDescription</key>
    <string>用于扫描并清理桌面上的旧安装包。</string>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>仅在您手动选择文稿目录进行空间分析时读取目录体积。</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>用于扫描下载目录中的 dmg、pkg 等安装包并清理。</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

# 优先使用本机固定的 Apple Development 证书签名，避免每次重编改变 ad-hoc 哈希导致 macOS 反复弹 TCC 权限框
SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | grep "Apple Development" | head -n 1 | awk '{print $2}' || true)"
if [ -n "$SIGN_ID" ]; then
  echo "==> Signing with persistent identity: $SIGN_ID"
  codesign --force --deep --sign "$SIGN_ID" "$APP_BUNDLE"
else
  echo "==> Signing with ad-hoc identity"
  codesign --force --deep --sign - "$APP_BUNDLE" 2>/dev/null || true
fi

echo "==> Done! App bundle ready at: $APP_BUNDLE"
