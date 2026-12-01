#!/bin/bash
# Движок приложения «Перенос плагинов».
# list    — показать плагины, которые ещё не в выбранной папке
# prepare — скопировать их в выбранную папку (от имени пользователя)
# finish  — заменить оригиналы ссылками (нужен администратор)
#
# ВАЖНО: AU (.component) не переносим — macOS не видит их через ссылки.
# Плагины, уже лежащие на диске, но в другой папке, тоже переносятся.

MODE="${1:-list}"
EXT="${2:-$HOME/Music/PluginVault}"
QUEUE="$HOME/Library/Application Support/PluginVault/mover.queue"
LIST="$HOME/Library/Application Support/PluginVault/mover.list"
mkdir -p "$HOME/Library/Application Support/PluginVault"; chmod 700 "$HOME/Library/Application Support/PluginVault" 2>/dev/null

realpath_of() {
  /usr/bin/perl -MCwd=realpath -e 'print realpath($ARGV[0]) if -e $ARGV[0]' "$1" 2>/dev/null
}

# Приводим путь к каноническому виду (например /tmp -> /private/tmp)
if [ -d "$EXT" ]; then
  _r="$(realpath_of "$EXT")"; [ -n "$_r" ] && EXT="$_r"
fi
EXT="${EXT%/}"

# Формат строки: тип \t раздел \t откуда_копировать \t что_заменить \t имя
collect_sources() {
  for d in "/Library/Audio/Plug-Ins/Components" "/Library/Audio/Plug-Ins/VST3" "/Library/Audio/Plug-Ins/VST" \
           "$HOME/Library/Audio/Plug-Ins/Components" "$HOME/Library/Audio/Plug-Ins/VST3" "$HOME/Library/Audio/Plug-Ins/VST"; do
    [ -d "$d" ] || continue
    case "$d" in
      */Components) kind="Components" ;;
      */VST3)       kind="VST3" ;;
      */VST)        kind="VST" ;;
      *) continue ;;
    esac
    [ "$kind" = "Components" ] && continue
    for src in "$d"/*; do
      [ -e "$src" ] || [ -L "$src" ] || continue
      name="$(basename "$src")"
      case "$name" in .DS_Store|._*) continue ;; esac

      if [ -L "$src" ]; then
        data="$(realpath_of "$src")"
        [ -n "$data" ] || { printf 'BROKEN\t%s\t-\t%s\t%s\n' "$kind" "$src" "$name"; continue; }
        case "$data" in
          "$EXT"/*) continue ;;   # уже в нужной папке
        esac
        printf 'RELINK\t%s\t%s\t%s\t%s\n' "$kind" "$data" "$src" "$name"
      else
        printf 'REAL\t%s\t%s\t%s\t%s\n' "$kind" "$src" "$src" "$name"
      fi
    done
  done
}

case "$MODE" in
  list)
    collect_sources > "$LIST"
    while IFS=$'\t' read -r type kind data src name; do
      printf '%s|%s\n' "$kind" "$name"
    done < "$LIST"
    echo "COUNT=$(wc -l < "$LIST" | tr -d ' ')"
    ;;

  prepare)
    : > "$QUEUE"
    mkdir -p "$EXT/Components" "$EXT/VST3" "$EXT/VST" 2>/dev/null
    if ! touch "$EXT/.dsh_write_test" 2>/dev/null; then
      echo "ERR|В выбранную папку нельзя записать"
      echo "COUNT=0"; echo "FAILED=0"; exit 0
    fi
    rm -f "$EXT/.dsh_write_test"

    collect_sources > "$LIST"
    : > "$QUEUE"
    moved=0; failed=0
    while IFS=$'\t' read -r type kind data src name; do
      [ "$type" = "BROKEN" ] && { echo "ERR|$name — ссылка сломана"; failed=$((failed+1)); continue; }
      dst="$EXT/$kind/$name"
      mkdir -p "$EXT/$kind"
      rm -rf "$dst" 2>/dev/null
      if ditto "$data" "$dst" 2>/dev/null; then
        printf '%s\t%s\t%s\t%s\n' "$kind" "$data" "$src" "$name" >> "$QUEUE"
        echo "OK|$name"
        moved=$((moved+1))
      else
        echo "ERR|$name — не удалось скопировать"
        failed=$((failed+1))
      fi
    done < "$LIST"
    echo "COUNT=$moved"
    echo "FAILED=$failed"
    ;;

  finish)
    [ -f "$QUEUE" ] || { echo "COUNT=0"; exit 0; }
    done_n=0; err_n=0
    while IFS=$'\t' read -r kind data src name; do
      [ "$kind" = "Components" ] && continue
      dst="$EXT/$kind/$name"
      [ -e "$dst" ] || { echo "ERR|$name — копии нет"; err_n=$((err_n+1)); continue; }
      case "$kind" in VST3|VST) ;; *) echo "ERR|$name — недопустимый тип"; err_n=$((err_n+1)); continue ;; esac
      case "$src" in
        /Library/Audio/Plug-Ins/*|"$HOME"/Library/Audio/Plug-Ins/*) ;;
        *) echo "ERR|$name — путь вне каталогов плагинов"; err_n=$((err_n+1)); continue ;;
      esac
      case "$dst" in "$EXT"/*) ;; *) echo "ERR|$name — цель вне хранилища"; err_n=$((err_n+1)); continue ;; esac
      backup="$src.__vault_backup__"
      if mv "$src" "$backup" 2>/dev/null; then
        if ln -s "$dst" "$src" 2>/dev/null; then
          rm -rf "$backup" 2>/dev/null
          done_n=$((done_n+1))
        else
          mv "$backup" "$src" 2>/dev/null
          echo "ERR|$name — не удалось создать ссылку, оригинал восстановлен"
          err_n=$((err_n+1))
        fi
      else
        echo "ERR|$name — нет прав"
        err_n=$((err_n+1))
      fi
    done < "$QUEUE"
    echo "COUNT=$done_n"
    echo "FAILED=$err_n"
    ;;

  repair)
    fixed=0; broken=0
    for d in "/Library/Audio/Plug-Ins/Components" "$HOME/Library/Audio/Plug-Ins/Components"; do
      [ -d "$d" ] || continue
      for link in "$d"/*; do
        [ -L "$link" ] || continue
        t="$(/usr/bin/perl -MCwd=realpath -e 'print realpath($ARGV[0]) if -e $ARGV[0]' "$link" 2>/dev/null)"
        if [ -n "$t" ] && rm -f "$link" && ditto "$t" "$link" 2>/dev/null; then
          fixed=$((fixed+1))
        else
          broken=$((broken+1))
        fi
      done
    done
    echo "COUNT=$fixed"
    echo "FAILED=$broken"
    ;;

  *)
    echo "ERR|неизвестный режим"
    ;;
esac
exit 0
