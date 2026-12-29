#!/bin/bash
# Сборка Plugin Vault в готовое .app (универсальное: Apple Silicon + Intel, macOS 11+)
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Plugin Vault.app"
BIN="PluginVault"
MIN_MACOS="11.0"

echo "==> Компиляция под Apple Silicon (arm64), macOS ${MIN_MACOS}+…"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -swift-version 5 -O -target "arm64-apple-macos${MIN_MACOS}" \
  -o /tmp/pv-arm64 Sources/*.swift -framework Cocoa

echo "==> Компиляция под Intel (x86_64), macOS ${MIN_MACOS}+…"
STUB=""
COMPAT="/Library/Developer/CommandLineTools/usr/lib/swift/macosx/libswiftCompatibility56.a"
if [ -f "$COMPAT" ] && ! /usr/bin/lipo -info "$COMPAT" 2>/dev/null | grep -q x86_64; then
  # В некоторых сборках Command Line Tools нет x86_64-срезов libswiftCompatibility*.a.
  # Код не использует Swift Concurrency, поэтому два служебных маркера достаточно определить локально.
  cat > /tmp/pv-swiftcompat-stub.c <<'CEOF'
char swift_compat56 __asm__("__swift_FORCE_LOAD_$_swiftCompatibility56") = 0;
char swift_compatconc __asm__("__swift_FORCE_LOAD_$_swiftCompatibilityConcurrency") = 0;
CEOF
  /usr/bin/clang -target "x86_64-apple-macos${MIN_MACOS}" -c /tmp/pv-swiftcompat-stub.c -o /tmp/pv-swiftcompat-stub.o
  /usr/bin/ar rcs /tmp/libpvswiftcompat.a /tmp/pv-swiftcompat-stub.o
  STUB="-Xlinker /tmp/libpvswiftcompat.a"
fi
swiftc -swift-version 5 -O -target "x86_64-apple-macos${MIN_MACOS}" \
  -o /tmp/pv-x86_64 Sources/*.swift -framework Cocoa $STUB

/usr/bin/lipo -create /tmp/pv-arm64 /tmp/pv-x86_64 -output "$APP/Contents/MacOS/$BIN"
rm -f /tmp/pv-arm64 /tmp/pv-x86_64

echo "==> Копирование иконки…"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/UpdatePublicKey.txt "$APP/Contents/Resources/UpdatePublicKey.txt"
mkdir -p "$APP/Contents/Resources/Fonts"
cp Resources/Fonts/*.ttf "$APP/Contents/Resources/Fonts/"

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
	<key>CFBundleShortVersionString</key><string>2.2.0</string>
	<key>CFBundleVersion</key><string>220</string>
	<key>LSMinimumSystemVersion</key><string>11.0</string>
	<key>NSHighResolutionCapable</key><true/>
	<key>NSPrincipalClass</key><string>NSApplication</string>
	<key>ATSApplicationFontsPath</key><string>Fonts</string>
</dict>
</plist>
PLIST
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> Подпись…"
IDENTITY="${CODESIGN_IDENTITY:-$(/usr/bin/security find-identity -v -p codesigning 2>/dev/null | /usr/bin/awk '/Developer ID Application/ {print $2; exit}')}"
if [ -n "$IDENTITY" ]; then
  echo "    Developer ID: $IDENTITY"
  codesign --force --deep --options runtime --timestamp --sign "$IDENTITY" "$APP"
else
  echo "    Developer ID не найден — ad-hoc подпись (Gatekeeper предупредит на чужих Mac)"
  codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
fi

echo
echo "Готово: $APP"
/usr/bin/lipo -info "$APP/Contents/MacOS/$BIN"
echo "Запуск: open \"$APP\""
