#!/bin/bash

set -e

NONINTERACTIVE="${NONINTERACTIVE:-0}"

ERRORS=()

warn() {
  echo "  [!] ОШИБКА: $*" >&2
  ERRORS+=("$*")
}

print_error_report() {
  echo ""
  echo "==================== СПИСОК ОШИБОК (opencode/herdr) ===================="
  if [ "${#ERRORS[@]}" -eq 0 ]; then
    echo " Ошибок не обнаружено."
  else
    echo " Во время установки возникли ошибки:"
    local i=1
    for msg in "${ERRORS[@]}"; do
      echo "   $i) $msg"
      i=$((i + 1))
    done
    echo " Установка в целом завершена, но перечисленное могло не настроиться."
  fi
  echo "========================================================================"
}

retry() {
  local tries="$1"; shift
  local i=1
  while :; do
    if "$@"; then
      return 0
    fi
    if [ "$i" -ge "$tries" ]; then
      return 1
    fi
    echo "  ...попытка $i/$tries не удалась, повторяю через 2 сек..." >&2
    i=$((i + 1))
    sleep 2
  done
}

agree() {
  if [ "$NONINTERACTIVE" = "1" ]; then
    echo "  (неинтерактивный режим: \"$1\" -> да)"
    return 0
  fi
  local reply
  read -rp "$1 [Y/n]: " reply
  case "$reply" in
    n|N|н|Н) return 1 ;;
    *) return 0 ;;
  esac
}

if [ "$NONINTERACTIVE" != "1" ] && [ ! -t 0 ]; then
  if ! exec 0< /dev/tty 2> /dev/null; then
    echo "[X] Не найден интерактивный терминал. Скачайте скрипт и запустите файлом: bash install_opencode.sh" >&2
    exit 1
  fi
fi

echo "=== Установка herdr и opencode ==="

HERDR_OK=0
if command -v herdr > /dev/null 2>&1; then
  HERDR_OK=1
  echo "herdr уже установлен — пропускаем."
elif ! agree "Установить herdr (рантайм для coding-агентов)?"; then
  echo "Пропускаем установку herdr."
else
  if (set -o pipefail; retry 3 curl -fsSL https://herdr.dev/install.sh | sh); then
    HERDR_OK=1
    echo "herdr установлен."
  else
    warn "Не удалось установить herdr."
  fi
fi

OPENCODE_OK=0
if command -v opencode > /dev/null 2>&1; then
  OPENCODE_OK=1
  echo "opencode уже установлен — пропускаем."
elif ! agree "Установить opencode (CLI для разработки с AI)?"; then
  echo "Пропускаем установку opencode."
else
  if (set -o pipefail; retry 3 curl -fsSL https://opencode.ai/install | bash); then
    OPENCODE_OK=1
    echo "opencode установлен."
  else
    warn "Не удалось установить opencode."
  fi
fi

echo ""
echo "================================================================="
if [ "$HERDR_OK" = "1" ]; then
  echo "   - herdr: рантайм для coding-агентов (установлен)"
fi
if [ "$OPENCODE_OK" = "1" ]; then
  echo "   - opencode: CLI для разработки с AI (установлен)"
fi
echo "================================================================="

print_error_report
exit 0
