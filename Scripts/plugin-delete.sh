#!/bin/bash
# Удаляет плагины из списка (по одному пути в строке).
# Сначала пробует переместить в Корзину, при неудаче сообщает FAIL.
set -u

LISTFILE="$1"
TRASH="$HOME/.Trash"
DIRS="/Library/Audio/Plug-Ins/Components
/Library/Audio/Plug-Ins/VST3
/Library/Audio/Plug-Ins/VST
$HOME/Library/Audio/Plug-Ins/Components
$HOME/Library/Audio/Plug-Ins/VST3
$HOME/Library/Audio/Plug-Ins/VST"

remove_links_to() {
  _t="$1"
  while IFS= read -r d; do
    [ -d "$d" ] || continue
    for l in "$d"/*; do
      [ -L "$l" ] || continue
      _r="$(/usr/bin/perl -MCwd=realpath -e 'print realpath($ARGV[0]) if -e $ARGV[0]' "$l" 2>/dev/null)"
      [ "$_r" = "$_t" ] && rm -f "$l" 2>/dev/null
    done
  done <<< "$DIRS"
}

while IFS= read -r p; do
  [ -n "$p" ] || continue
  if [ ! -e "$p" ] && [ ! -L "$p" ]; then
    echo "FAIL|$p"
    continue
  fi

  remove_links_to "$p" 2>/dev/null

  name="$(basename "$p")"
  dest="$TRASH/$name"
  if [ -e "$dest" ]; then
    dest="$TRASH/${name%.*}-$(date +%H%M%S).${name##*.}"
  fi

  if mv "$p" "$dest" 2>/dev/null; then
    echo "OK|$p"
  else
    echo "FAIL|$p"
  fi
done < "$LISTFILE"
