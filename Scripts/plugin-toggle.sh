#!/bin/bash
# Включение/выключение плагина.
#   plugin-toggle.sh disable <путь_плагина>
#   plugin-toggle.sh enable  <путь_плагина>   (путь, который был у плагина)
set -u

MODE="${1:-}"
ORIG="${2:-}"
DIS="$HOME/Library/Application Support/PluginVault/Disabled"
MANIFEST="$DIS/manifest.tsv"
mkdir -p "$DIS"
touch "$MANIFEST"

kind_of() {
  case "${1##*.}" in
    component) echo "Components" ;;
    vst3)      echo "VST3" ;;
    vst)       echo "VST" ;;
    aaxplugin) echo "AAX" ;;
    *)         echo "Other" ;;
  esac
}

case "$MODE" in
  disable)
    [ -e "$ORIG" ] || [ -L "$ORIG" ] || { echo "ERR|нет файла"; exit 0; }
    kind="$(kind_of "$ORIG")"
    name="$(basename "$ORIG")"
    mkdir -p "$DIS/$kind"
    if [ -e "$DIS/$kind/$name" ] || [ -L "$DIS/$kind/$name" ]; then
      echo "ERR|такой плагин уже выключен"
      exit 0
    fi
    if mv "$ORIG" "$DIS/$kind/$name" 2>/dev/null; then
      /usr/bin/awk -F'\t' -v k="$kind" -v p="$ORIG" '!($1==k && $2==p)' "$MANIFEST" > "$MANIFEST.tmp" 2>/dev/null && mv "$MANIFEST.tmp" "$MANIFEST" 2>/dev/null
      printf '%s\t%s\n' "$kind" "$ORIG" >> "$MANIFEST"
      echo "OK|выключен"
    else
      echo "ERR|не удалось выключить"
    fi
    ;;

  enable)
    kind="$(kind_of "$ORIG")"
    name="$(basename "$ORIG")"
    stored="$DIS/$kind/$name"
    if [ ! -e "$stored" ] && [ ! -L "$stored" ]; then echo "ERR|нет выключенной копии"; exit 0; fi
    mkdir -p "$(dirname "$ORIG")"
    if mv "$stored" "$ORIG" 2>/dev/null; then
      /usr/bin/awk -F'\t' -v k="$kind" -v p="$ORIG" '!($1==k && $2==p)' "$MANIFEST" > "$MANIFEST.tmp" 2>/dev/null && mv "$MANIFEST.tmp" "$MANIFEST" 2>/dev/null
      echo "OK|включён"
    else
      echo "ERR|не удалось включить"
    fi
    ;;

  *)
    echo "ERR|неизвестный режим"
    ;;
esac
exit 0
