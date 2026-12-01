#!/bin/bash
# Публикация Plugin Vault на GitHub.
# Использование:  GITHUB_TOKEN=... ./publish.sh [имя-репозитория]
set -euo pipefail
cd "$(dirname "$0")"

: "${GITHUB_TOKEN:?Укажите GITHUB_TOKEN (Personal Access Token со scope repo)}"
REPO="${1:-plugin-vault}"

echo "==> Проверяю токен…"
USER_JSON=$(curl -sf -H "Authorization: Bearer $GITHUB_TOKEN" -H "Accept: application/vnd.github+json" https://api.github.com/user) || {
  echo "Токен не принят GitHub."; exit 1; }
LOGIN=$(printf '%s' "$USER_JSON" | /usr/bin/python3 -c 'import sys,json; print(json.load(sys.stdin)["login"])')
echo "    аккаунт: $LOGIN"

echo "==> Создаю репозиторий ${REPO}…"
CODE=$(curl -s -o /tmp/gh_repo.json -w '%{http_code}' \
  -X POST -H "Authorization: Bearer $GITHUB_TOKEN" -H "Accept: application/vnd.github+json" \
  https://api.github.com/user/repos \
  -d "{\"name\":\"$REPO\",\"description\":\"Менеджер аудио-плагинов для macOS (VST/VST3/AU/AAX)\",\"private\":false,\"has_issues\":true,\"has_wiki\":false}")
case "$CODE" in
  201) echo "    создан" ;;
  422) echo "    уже существует — обновляю" ;;
  *)   echo "    ошибка $CODE:"; cat /tmp/gh_repo.json; exit 1 ;;
esac

echo "==> Пушу код…"
git remote remove origin 2>/dev/null || true
git remote add origin "https://x-access-token:${GITHUB_TOKEN}@github.com/${LOGIN}/${REPO}.git"
git branch -M main
git push -u origin main
git remote set-url origin "https://github.com/${LOGIN}/${REPO}.git"

echo
echo "Готово: https://github.com/${LOGIN}/${REPO}"
