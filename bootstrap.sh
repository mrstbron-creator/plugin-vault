#!/bin/bash
# Полная настройка GitHub-страницы: публикация Plugin Vault, бэкап и удаление старых репозиториев,
# профильный README. Запуск: GITHUB_TOKEN=... ./bootstrap.sh
set -uo pipefail
cd "$(dirname "$0")"

: "${GITHUB_TOKEN:?Нужен GITHUB_TOKEN}"
API="https://api.github.com"
AUTH=(-H "Authorization: Bearer $GITHUB_TOKEN" -H "Accept: application/vnd.github+json")

py() { /usr/bin/python3 -c "$@"; }

echo "==> 1. Проверка токена"
ME=$(curl -sf "${AUTH[@]}" "$API/user") || { echo "Токен не принят"; exit 1; }
LOGIN=$(printf '%s' "$ME" | py 'import sys,json; print(json.load(sys.stdin)["login"])')
echo "    аккаунт: $LOGIN"

echo "==> 2. Бэкап старых репозиториев"
BK="$HOME/GitHub-backup"
mkdir -p "$BK"
for r in 00001 0001 GA; do
  if [ -d "$BK/$r/.git" ]; then echo "    $r: уже есть"; continue; fi
  git clone -q "$(printf 'https://x-access-token:%s@github.com/%s/%s.git' "$GITHUB_TOKEN" "$LOGIN" "$r")" "$BK/$r" 2>/dev/null \
    && echo "    $r: сохранён в $BK/$r" || echo "    $r: не удалось (пустой или нет доступа)"
done

echo "==> 3. Публикация plugin-vault"
if ! curl -sf "${AUTH[@]}" "$API/repos/$LOGIN/plugin-vault" >/dev/null; then
  curl -s -X POST "${AUTH[@]}" "$API/user/repos" \
    -d '{"name":"plugin-vault","description":"Менеджер аудио-плагинов для macOS (VST/VST3/AU/AAX)","private":false,"has_wiki":false}' >/dev/null
  echo "    репозиторий создан"
fi
git remote remove origin 2>/dev/null
git remote add origin "$(printf 'https://x-access-token:%s@github.com/%s/plugin-vault.git' "$GITHUB_TOKEN" "$LOGIN")"
git branch -M main
if git push -q -f -u origin main; then echo "    код загружен"; else echo "    ОШИБКА пуша (нет права Contents: write)"; fi
git remote set-url origin "https://github.com/$LOGIN/plugin-vault.git"

echo "==> 4. Описание и теги репозитория"
curl -s -X PATCH "${AUTH[@]}" "$API/repos/$LOGIN/plugin-vault" \
  -d '{"description":"Менеджер аудио-плагинов для macOS (VST/VST3/AU/AAX)","topics":["macos","swift","audio","vst","vst3","audiounit","logic-pro","plugin-manager"]}' >/dev/null \
  && echo "    готово"

echo "==> 5. Удаление старых репозиториев"
for r in 00001 0001 GA; do
  if [ ! -d "$BK/$r/.git" ]; then echo "    $r: ПРОПУСК — нет локальной копии"; continue; fi
  CODE=$(curl -s -o /dev/null -w '%{http_code}' -X DELETE "${AUTH[@]}" "$API/repos/$LOGIN/$r")
  case "$CODE" in
    204) echo "    $r: удалён" ;;
    403|404) echo "    $r: нет прав или не найден ($CODE)" ;;
    *) echo "    $r: ошибка $CODE" ;;
  esac
done

echo "==> 6. Профильный README"
PROFILE_REPO="$LOGIN"
if ! curl -sf "${AUTH[@]}" "$API/repos/$LOGIN/$PROFILE_REPO" >/dev/null; then
  curl -s -X POST "${AUTH[@]}" "$API/user/repos" \
    -d "{\"name\":\"$PROFILE_REPO\",\"description\":\"Профиль\",\"private\":false,\"auto_init\":false}" >/dev/null
fi
README=$(cat <<'MD'
# Привет 👋

**Plugin Vault** — менеджер аудио-плагинов для macOS.

- 🔍 Находит все VST, VST3, AU и AAX на компьютере
- 🗂 Группирует по форматам, категориям и производителям
- 🎚 Включает и выключает плагины одним тумблером
- 💾 Переносит VST3/VST на внешний диск
- 🗑 Удаляет лишнее — в Корзину, с восстановлением

👉 **[Plugin Vault](https://github.com/mrstbron-creator/plugin-vault)**

> AU-плагины нельзя выносить на внешний диск — macOS не регистрирует их через ссылки.
MD
)
CONTENT=$(printf '%s' "$README" | base64)
curl -s -X PUT "${AUTH[@]}" "$API/repos/$LOGIN/$PROFILE_REPO/contents/README.md" \
  -d "{\"message\":\"Профильный README\",\"content\":\"$CONTENT\"}" >/dev/null \
  && echo "    профильный README создан"

echo
echo "Готово: https://github.com/$LOGIN"
