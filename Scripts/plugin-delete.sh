#!/bin/bash
# Удаление плагинов. На вход — файл со строками: фактический_путь <TAB> путь_в_списке
# Сначала убираем ссылки на плагин, затем переносим в Корзину.
# Если Корзина недоступна (macOS-ограничение) — в папку удалённых Plugin Vault.
set -u

LISTFILE="$1"
TRASH="$HOME/.Trash"
FALLBACK="$HOME/Library/Application Support/PluginVault/Deleted"
DIRS="/Library/Audio/Plug-Ins/Components
/Library/Audio/Plug-Ins/VST3
/Library/Audio/Plug-Ins/VST
$HOME/Library/Audio/Plug-Ins/Components
$HOME/Library/Audio/Plug-Ins/VST3
$HOME/Library/Audio/Plug-Ins/VST"

remove_links_to() {
  _t="$1"
  [ -n "$_t" ] || return 0
  while IFS= read -r d; do
    [ -d "$d" ] || continue
    for l in "$d"/*; do
      [ -L "$l" ] || continue
      _r="$(/usr/bin/perl -MCwd=realpath -e 'print realpath($ARGV[0]) if -e $ARGV[0]' "$l" 2>/dev/null)"
      [ "$_r" = "$_t" ] && rm -f "$l" 2>/dev/null
    done
  done <<< "$DIRS"
}

while IFS=$'\t' read -r actual original; do
  [ -n "$actual" ] || continue
  [ -n "$original" ] || original="$actual"

  if [ ! -e "$actual" ] && [ ! -L "$actual" ]; then
    echo "FAIL|$original|файл не найден"
    continue
  fi

  remove_links_to "$actual" 2>/dev/null
  if [ -f "$HOME/Library/Application Support/PluginVault/Disabled/manifest.tsv" ]; then
    /usr/bin/awk -F'\t' -v p="$original" -v a="$actual" '$2!=p && $3!=a' \
      "$HOME/Library/Application Support/PluginVault/Disabled/manifest.tsv" > /tmp/.pv_manifest.$$ 2>/dev/null \
      && mv /tmp/.pv_manifest.$$ "$HOME/Library/Application Support/PluginVault/Disabled/manifest.tsv" 2>/dev/null
  fi

  case "$actual" in
    *.component|*.vst3|*.vst|*.aaxplugin|*/PluginVault/Disabled/*) ;;
    *) echo "FAIL|$original|не похоже на плагин"; continue ;;
  esac

  name="$(basename "$actual")"
  dest="$TRASH/$name"
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    dest="$TRASH/${name}-$(date +%Y%m%d-%H%M%S)-$$-$RANDOM"
  fi

  if mv "$actual" "$dest" 2>/dev/null; then
    echo "OK|$original|в Корзину"
    continue
  fi

  mkdir -p "$FALLBACK" 2>/dev/null
  dest2="$FALLBACK/$(date +%Y%m%d-%H%M%S)-$$-$RANDOM-$name"
  if mv "$actual" "$dest2" 2>/dev/null; then
    echo "OK|$original|в папку удалённых"
  else
    echo "FAIL|$original|нет прав"
  fi
done < "$LISTFILE"
