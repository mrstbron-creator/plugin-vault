#!/bin/bash
# Сканер для Plugin Vault.
# Поля: имя \t путь \t формат \t производитель \t категория \t КБ \t версия \t bundleID \t архитектура \t изменён \t ссылка \t включён \t где_лежит
set -u

DIS="$HOME/Library/Application Support/PluginVault/Disabled"

DIRS="/Library/Audio/Plug-Ins/Components
/Library/Audio/Plug-Ins/VST3
/Library/Audio/Plug-Ins/VST
$HOME/Library/Audio/Plug-Ins/Components
$HOME/Library/Audio/Plug-Ins/VST3
$HOME/Library/Audio/Plug-Ins/VST"

format_of() {
  case "${1##*.}" in
    component) echo "AU" ;;
    vst3)      echo "VST3" ;;
    vst)       echo "VST" ;;
    aaxplugin) echo "AAX" ;;
    *)         echo "?" ;;
  esac
}

vendor_of() {
  _p="$1"; _n="$(basename "$1")"
  case "$_n" in
    *WaveShell*|*Waves*)               echo "Waves"; return ;;
    *Guitar\ Rig*|*Kontakt*|*Reaktor*|*Massive*|*Battery*|*Absynth*|*FM8*|*Super\ 8*|*Raum*) echo "Native Instruments"; return ;;
    *EZbass*|*EZdrummer*|*EZkeys*|*Superior\ Drummer*) echo "Toontrack"; return ;;
    *Addictive\ Drums*|*Addictive\ Keys*) echo "XLN Audio"; return ;;
    *Ozone*|*Neutron*|*Nectar*|*iZotope*|*iZOzone*) echo "iZotope"; return ;;
    *Pro\ Tools*|*Avid*)               echo "Avid"; return ;;
  esac
  _a="$(/usr/bin/codesign -dv --verbose=2 "$_p" 2>&1 | sed -n 's/^Authority=Developer ID Application: //p' | head -1)"
  if [ -n "$_a" ]; then
    echo "$_a" | sed -E 's/ \([A-Z0-9]+\)$//; s/,?[[:space:]]*(Inc|LLC|Ltd|GmbH|AG|BV|AB|S\.A\.|Corporation|Corp)\.?$//'
    return
  fi
  case "$_p" in
    */Waves/*) echo "Waves"; return ;;
    */Avid/*)  echo "Avid"; return ;;
  esac
  echo "Другие"
}

plist_val() { /usr/bin/plutil -extract "$2" raw -o - "$1/Contents/Info.plist" 2>/dev/null; }
category_from_type() {
  case "$1" in
    aufx|aumf) echo "Effect" ;;
    aumu|augn) echo "Instrument" ;;
    aumi)      echo "MIDI" ;;
    *)         echo "" ;;
  esac
}

TMPD="$(mktemp -d /tmp/dsh-rich.XXXXXX)"
trap 'rm -rf "$TMPD"' EXIT

MODE="${1:-fast}"

/usr/bin/mdfind "kMDItemFSName == '*.component'c || kMDItemFSName == '*.vst3'c || kMDItemFSName == '*.vst'c || kMDItemFSName == '*.aaxplugin'c" 2>/dev/null | sort -u > "$TMPD/found"
if [ ! -s "$TMPD/found" ] || [ "$MODE" = "full" ]; then
  /usr/bin/find / -maxdepth 12 \
    \( -name "*.component" -o -name "*.vst3" -o -name "*.vst" -o -name "*.aaxplugin" \) \
    -not -path "/System/*" -not -path "/private/*" -not -path "*/.Trash/*" \
    -not -path "*/node_modules/*" -not -path "*/Caches/*" -not -path "*/PLAGIN/_removed/*" \
    2>/dev/null | sort -u >> "$TMPD/found.raw"
  cat "$TMPD/found" "$TMPD/found.raw" 2>/dev/null | sort -u > "$TMPD/found2"
  mv "$TMPD/found2" "$TMPD/found"
fi

: > "$TMPD/links"
while IFS= read -r d; do
  [ -d "$d" ] || continue
  for l in "$d"/*; do
    [ -L "$l" ] || continue
    t="$(/usr/bin/perl -MCwd=realpath -e 'print realpath($ARGV[0]) if -e $ARGV[0]' "$l" 2>/dev/null)"
    [ -n "$t" ] && printf '%s\t%s\n' "$t" "$l" >> "$TMPD/links"
  done
done <<< "$DIRS"

: > "$TMPD/cats"
while IFS= read -r p; do
  case "$p" in */System/*|*/private/*) continue ;; esac
  [ "${p##*.}" = "component" ] || continue
  c="$(category_from_type "$(plist_val "$p" "AudioComponents.0.type")")"
  [ -n "$c" ] && printf '%s\t%s\n' "$(basename "$p" .component)" "$c" >> "$TMPD/cats"
done < "$TMPD/found"

emit() {
  _path="$1"; _stored="$2"; _en="$3"; _broken="${4:-0}"
  _fmt="$(format_of "$_path")"
  _name="$(basename "$_path")"
  _base="${_name%.*}"
  _bytes="$(/usr/bin/mdls -name kMDItemFSSize -raw "$_stored" 2>/dev/null)"
  case "$_bytes" in
    ''|0|*[!0-9]*) _kb="$(du -sk "$_stored" 2>/dev/null | cut -f1)"; [ -n "$_kb" ] || _kb=0 ;;
    *) _kb=$((_bytes / 1024)) ;;
  esac
  _link="$(awk -F'\t' -v p="$_stored" '$1==p {print $2; exit}' "$TMPD/links")"
  [ -z "$_link" ] && _link="-"
  _ver="$(plist_val "$_stored" CFBundleShortVersionString)"
  [ -z "$_ver" ] && _ver="$(plist_val "$_stored" CFBundleVersion)"
  _bid="$(plist_val "$_stored" CFBundleIdentifier)"
  _exe="$(plist_val "$_stored" CFBundleExecutable)"
  _arch=""
  if [ -n "$_exe" ] && [ -f "$_stored/Contents/MacOS/$_exe" ]; then
    _arch="$(/usr/bin/lipo -archs "$_stored/Contents/MacOS/$_exe" 2>/dev/null)"
  fi
  _mod="$(/bin/date -r "$_stored" '+%d.%m.%Y' 2>/dev/null)"
  _cat=""
  if [ "$_fmt" = "AU" ]; then
    _cat="$(category_from_type "$(plist_val "$_stored" "AudioComponents.0.type")")"
  else
    _cat="$(awk -F'\t' -v b="$_base" '$1==b {print $2; exit}' "$TMPD/cats")"
  fi
  [ -z "$_cat" ] && _cat="Effect"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$_name" "$_path" "$_fmt" "$(vendor_of "$_stored")" "$_cat" "$_kb" \
    "${_ver:--}" "${_bid:--}" "${_arch:--}" "${_mod:--}" "$_link" "$_en" "$_stored" "$_broken"
}

while IFS= read -r p; do
  case "$p" in
    /System/*|/private/*|*/.Trash/*|*/.Trashes/*|*/Caches/*|*PluginVault/Disabled*|*PluginVault/Deleted*|*/PLAGIN/_removed/*|*PluginVault-Removed*) continue ;;
    *"/Contents/PlugIns/"*|*".bundle/Contents/"*) continue ;;
  esac
  [ -L "$p" ] && continue
  [ -e "$p" ] || continue
  emit "$p" "$p" "1"
done < "$TMPD/found"

# битые ссылки (диск отключён или переименован)
while IFS= read -r d; do
  [ -d "$d" ] || continue
  for l in "$d"/*; do
    [ -L "$l" ] || continue
    t="$(/usr/bin/perl -MCwd=realpath -e 'print realpath($ARGV[0]) if -e $ARGV[0]' "$l" 2>/dev/null)"
    [ -n "$t" ] && continue
    emit "$l" "$l" "1" "1"
  done
done <<< "$DIRS"

# выключенные плагины
if [ -f "$DIS/manifest.tsv" ]; then
  while IFS=$'\t' read -r kind orig; do
    [ -n "$orig" ] || continue
    name="$(basename "$orig")"
    stored="$DIS/$kind/$name"
    { [ -e "$stored" ] || [ -L "$stored" ]; } || continue
    emit "$orig" "$stored" "0"
  done < "$DIS/manifest.tsv"
fi

exit 0
