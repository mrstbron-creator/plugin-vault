#!/bin/bash
# Выпуск обновления Plugin Vault на GitHub.
# Использование:  GITHUB_TOKEN=... ./release.sh 1.3.0 "Plugin Vault 1.3" "Что нового"
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${1:?Укажите версию, например 1.3.0}"
NAME="${2:-Plugin Vault $VERSION}"
NOTES="${3:-}"
NOTES=$(printf '%b' "$NOTES")
: "${GITHUB_TOKEN:?Нужен GITHUB_TOKEN}"

echo "==> Версия $VERSION"
/usr/bin/sed -i '' "s#<key>CFBundleShortVersionString</key><string>[^<]*</string>#<key>CFBundleShortVersionString</key><string>${VERSION}</string>#" build.sh
/usr/bin/sed -i '' "s#<key>CFBundleVersion</key><string>[^<]*</string>#<key>CFBundleVersion</key><string>${VERSION//./}</string>#" build.sh

echo "==> Сборка"
./build.sh >/dev/null

ZIP="/tmp/PluginVault-${VERSION}.zip"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "build/Plugin Vault.app" "$ZIP"
echo "    архив: $ZIP ($(du -h "$ZIP" | cut -f1))"

KEY="${PV_SIGNING_KEY_FILE:-.signing/ed25519_private.b64}"
if [ ! -f "$KEY" ]; then
  echo "Ошибка: нет ключа подписи $KEY" >&2
  exit 1
fi
SIG="${ZIP}.sig"
rm -f "$SIG"
/usr/bin/swift Tools/sign_update.swift "$KEY" "$ZIP" "$SIG"
echo "    подпись: $SIG"

if [ -n "${NOTARY_PROFILE:-}" ]; then
  echo "==> Нотаризация (профиль $NOTARY_PROFILE)"
  xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "build/Plugin Vault.app" || true
  ditto -c -k --sequesterRsrc --keepParent "build/Plugin Vault.app" "$ZIP"
  /usr/bin/swift Tools/sign_update.swift "$KEY" "$ZIP" "$SIG"
fi

echo "==> Коммит и push"
git add -A
git -c user.name="Plugin Vault" -c user.email="pluginvault@users.noreply.github.com" commit -m "Релиз ${VERSION}" >/dev/null 2>&1 || true
git push -q "https://x-access-token:${GITHUB_TOKEN}@github.com/mrstbron-creator/plugin-vault.git" main

echo "==> Создаю GitHub Release"
LOGIN=$(curl -sf -H "Authorization: Bearer $GITHUB_TOKEN" -H "Accept: application/vnd.github+json" https://api.github.com/user \
  | /usr/bin/python3 -c 'import sys,json; print(json.load(sys.stdin)["login"])')

BODY=$(/usr/bin/python3 -c 'import json,sys; print(json.dumps({"tag_name":"v"+sys.argv[1],"name":sys.argv[2],"body":sys.argv[3],"draft":False,"prerelease":False}))' "$VERSION" "$NAME" "$NOTES")
RESP=$(curl -s -X POST -H "Authorization: Bearer $GITHUB_TOKEN" -H "Accept: application/vnd.github+json" \
  "https://api.github.com/repos/${LOGIN}/plugin-vault/releases" -d "$BODY")
RID=$(printf '%s' "$RESP" | /usr/bin/python3 -c 'import sys,json; print(json.load(sys.stdin).get("id",""))')
[ -n "$RID" ] || { echo "не удалось создать релиз:"; echo "$RESP"; exit 1; }

curl -s -o /dev/null -w "    загрузка: %{http_code}\n" -X POST \
  -H "Authorization: Bearer $GITHUB_TOKEN" -H "Content-Type: application/zip" \
  --data-binary @"$ZIP" \
  "https://uploads.github.com/repos/${LOGIN}/plugin-vault/releases/${RID}/assets?name=PluginVault-${VERSION}.zip"

curl -s -o /dev/null -w "    подпись: %{http_code}\n" -X POST \
  -H "Authorization: Bearer $GITHUB_TOKEN" -H "Content-Type: application/octet-stream" \
  --data-binary @"$SIG" \
  "https://uploads.github.com/repos/${LOGIN}/plugin-vault/releases/${RID}/assets?name=PluginVault-${VERSION}.zip.sig"

echo "Готово: https://github.com/${LOGIN}/plugin-vault/releases/tag/v${VERSION}"
