#!/bin/bash
# Сборка Plugin Vault в готовое .app
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Plugin Vault.app"
BIN="PluginVault"

echo "==> Компиляция…"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -swift-version 5 -O -o "$APP/Contents/MacOS/$BIN" Sources/*.swift -framework Cocoa

echo "==> Копирование скриптов и иконки…"
cp Scripts/*.sh "$APP/Contents/Resources/"
chmod 755 "$APP/Contents/Resources/"*.sh
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

echo "==> Info.plist…"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key><string>ru</string>
	<key>CFBundleExecutable</key><string>PluginVault</string>
	<key>CFBundleIconFile</key><string>AppIcon</string>
	<key>CFBundleIdentifier</key><string>com.pluginvault.app</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundleName</key><string>Plugin Vault</string>
	<key>CFBundleDisplayName</key><string>Plugin Vault</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>1.3.1</string>
	<key>CFBundleVersion</key><string>131</string>
	<key>LSMinimumSystemVersion</key><string>13.0</string>
	<key>NSHighResolutionCapable</key><true/>
	<key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> Подпись (ad-hoc)…"
codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

echo
echo "Готово: $APP"
echo "Запуск: open \"$APP\""
