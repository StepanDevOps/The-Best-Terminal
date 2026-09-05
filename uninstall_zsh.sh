#!/bin/bash

# =================================================================
#  The-Best-Terminal — ДЕИНСТАЛЛЯЦИЯ настроенного терминала
#  (Zsh + Oh My Zsh + p10k, Yazi, Neovim/AstroNvim, nano, баннер).
#
#  Скрипт удаляет ТОЛЬКО то, что ставил install_zsh.sh, и только
#  для ЦЕЛЕВОГО пользователя (см. --user). Оболочку root и других
#  пользователей не трогает. Системные базовые пакеты (zsh, git,
#  curl, unzip) НЕ удаляются — это могло бы сломать систему.
#
#  Цель = root допускается (--user root / INSTALL_USER=root), но требует
#  интерактивного подтверждения; в NONINTERACTIVE=1 нужен FORCE_ROOT=1.
#
#  Примеры:
#    bash uninstall_zsh.sh                  # от имени нужного пользователя
#    sudo -u user bash uninstall_zsh.sh     # от root ради пользователя user
#    sudo bash uninstall_zsh.sh --user user
#
#  Компоненты выбираются интерактивно (по умолчанию — удалить всё,
#  что обнаружено). В неинтерактивном режиме (NONINTERACTIVE=1)
#  удаляется всё обнаруженное.
# =================================================================

NONINTERACTIVE="${NONINTERACTIVE:-0}"

# ------------------- Обработка ошибок -------------------

ERRORS=()
CRIT_OCCURRED=0

warn() {
  echo "  [!] ОШИБКА: $*" >&2
  ERRORS+=("$*")
}

print_error_report() {
  echo ""
  echo "==================== СПИСОК ОШИБОК ===================="
  if [ "${#ERRORS[@]}" -eq 0 ]; then
    echo " Ошибок не обнаружено."
  else
    echo " Во время удаления возникли ошибки:"
    local i=1
    for msg in "${ERRORS[@]}"; do
      echo "   $i) $msg"
      i=$((i + 1))
    done
    if [ "${CRIT_OCCURRED:-0}" = "1" ]; then
      echo " Удаление ПРЕРВАНО из-за критической ошибки (см. выше)."
    else
      echo " Удаление в целом завершено, но перечисленное могло остаться."
    fi
  fi
  echo "======================================================="
}

die() {
  echo "" >&2
  echo "[X] КРИТИЧЕСКАЯ ОШИБКА: удаление прервано." >&2
  echo "    Причина: $*" >&2
  ERRORS+=("КРИТИЧЕСКАЯ ОШИБКА (удаление прервано): $*")
  CRIT_OCCURRED=1
  print_error_report
  exit 1
}

# ------------------- Права доступа -------------------

SUDO=""
if [ "$(id -u)" -ne 0 ]; then
  if command -v sudo > /dev/null 2>&1; then
    SUDO="sudo"
  else
    echo "[X] Запущено не от root, а sudo не найден." >&2
    echo "    Установите sudo или запустите скрипт от root." >&2
    exit 1
  fi
fi

# ------------------- Целевой пользователь -------------------

TARGET_USER=""
INSTALL_USER="${INSTALL_USER:-}"

while [ $# -gt 0 ]; do
  case "$1" in
    --user)
      TARGET_USER="${2:-}"
      if [ $# -ge 2 ]; then shift 2; else shift; fi
      ;;
    --user=*)
      TARGET_USER="${1#--user=}"
      shift
      ;;
    *)
      shift
      ;;
  esac
done
[ -z "$TARGET_USER" ] && TARGET_USER="$INSTALL_USER"

resolve_target() {
  if [ -n "$TARGET_USER" ]; then
    if ! getent passwd "$TARGET_USER" > /dev/null 2>&1; then
      die "Пользователь '$TARGET_USER' не существует в системе."
    fi
  elif [ "$(id -u)" -eq 0 ]; then
    if [ -n "$SUDO_USER" ] && [ "$SUDO_USER" != "root" ]; then
      TARGET_USER="$SUDO_USER"
    else
      die "Запуск от имени root без указания целевого пользователя.
    Укажите цель одним из способов:
      sudo -u <пользователь> bash uninstall_zsh.sh
      bash uninstall_zsh.sh --user <пользователь>
      INSTALL_USER=root bash -c \"\$(curl -sSL …/uninstall_zsh.sh)\"   # удаление для самого root
    (для root интерактивно потребуется подтверждение)"
    fi
  else
    TARGET_USER="$(id -un)"
  fi
  TARGET_HOME="$(getent passwd "$TARGET_USER" 2>/dev/null | cut -d: -f6)"
  if [ -z "$TARGET_HOME" ] || [ ! -d "$TARGET_HOME" ]; then
    die "Не удалось определить домашний каталог для пользователя '$TARGET_USER'."
  fi
  HOME="$TARGET_HOME"
  export HOME
}
resolve_target

# ------------------- Интерактивность -------------------

if [ "$NONINTERACTIVE" != "1" ] && [ ! -t 0 ]; then
  if ! exec 0< /dev/tty 2> /dev/null; then
    die "Не найден интерактивный терминал (запуск через пайп?). Скачайте скрипт и запустите файлом: bash uninstall_zsh.sh"
  fi
fi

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

# Подтверждение, если целью оказался root (защита от случайного удаления root).
confirm_root_target() {
  if [ "$TARGET_USER" != "root" ]; then
    return 0
  fi
  if [ "$NONINTERACTIVE" = "1" ]; then
    if [ "${FORCE_ROOT:-0}" = "1" ]; then
      echo "  (неинтерактивный режим: удаление для root разрешено через FORCE_ROOT=1)"
      return 0
    fi
    echo "  [!] Целевой пользователь — root, но NONINTERACTIVE=1 и FORCE_ROOT не задан." >&2
    echo "      Удаление для root пропущено. Принудительно: FORCE_ROOT=1 bash uninstall_zsh.sh --user root" >&2
    exit 0
  fi
  local reply
  read -rp "ВНИМАНИЕ: целевой пользователь — root. Будут удалены настройки root. Продолжить? [y/N]: " reply
  case "$reply" in
    y|Y|д|Д|yes|YES|Yes|да|Да|ДА) echo "  Удаление для root подтверждено." ;;
    *) echo "  Удаление для root отменено пользователем. Выход."; exit 0 ;;
  esac
}
confirm_root_target

# ------------------- Обнаружение компонентов -------------------

has_omz=0;   [ -d "$HOME/.oh-my-zsh" ] && has_omz=1
has_yazi=0;  [ -x "$HOME/.local/bin/yazi" ] && has_yazi=1
has_nvim=0
[ -x /opt/nvim-linux-x86_64/bin/nvim ] && has_nvim=1
[ -d "$HOME/.config/nvim" ] && has_nvim=1
has_nanorc=0; [ -f "$HOME/.nanorc" ] && has_nanorc=1
has_banner=0; grep -qF '# [the-best-terminal] banner' "$HOME/.zshrc" 2>/dev/null && has_banner=1
has_herdr=0; command -v herdr > /dev/null 2>&1 && has_herdr=1
has_opencode=0; command -v opencode > /dev/null 2>&1 && has_opencode=1

# ------------------- Выбор компонентов -------------------

RM_OMZ=0; RM_YAZI=0; RM_NVIM=0; RM_EXTRA=0; RM_HERDR=0; RM_OPENCODE=0

if [ "$has_omz" = "1" ] && agree "Удалить Oh My Zsh и снять zsh-настройки из ~/.zshrc (оболочку вернём на bash)?"; then
  RM_OMZ=1
fi
if [ "$has_yazi" = "1" ] && agree "Удалить Yazi (~/.local/bin/yazi, ya) и его блок из ~/.zshrc?"; then
  RM_YAZI=1
fi
if [ "$has_nvim" = "1" ] && agree "Удалить Neovim (/opt/nvim-linux-x86_64, AstroNvim, словари, win32yank) и его строку из ~/.zshrc?"; then
  RM_NVIM=1
fi
if { [ "$has_nanorc" = "1" ] || [ "$has_banner" = "1" ]; } && agree "Убрать наши дополнения: ~/.nanorc и баннер-гайд из ~/.zshrc?"; then
  RM_EXTRA=1
fi
if [ "$has_herdr" = "1" ] && agree "Удалить herdr (рантайм для coding-агентов)?"; then
  RM_HERDR=1
fi
if [ "$has_opencode" = "1" ] && agree "Удалить opencode (CLI для разработки с AI)?"; then
  RM_OPENCODE=1
fi

if [ "$RM_OMZ" = "0" ] && [ "$RM_YAZI" = "0" ] && [ "$RM_NVIM" = "0" ] && [ "$RM_EXTRA" = "0" ] && [ "$RM_HERDR" = "0" ] && [ "$RM_OPENCODE" = "0" ]; then
  echo "Ничего не выбрано для удаления. Выход."
  exit 0
fi

# ------------------- Утилиты удаления -------------------

rm_target() {
  local p="$1"
  if [ -e "$p" ] || [ -L "$p" ]; then
    if rm -rf "$p"; then
      echo "  Удалено: $p"
    else
      warn "Не удалось удалить: $p"
    fi
  fi
}

# Возврат оболочки целевого пользователя на bash (если сейчас zsh).
revert_shell() {
  local bashp cur
  bashp="$(command -v bash 2>/dev/null || echo /bin/bash)"
  cur="$(getent passwd "$TARGET_USER" 2>/dev/null | cut -d: -f7)"
  [ "$cur" = "$bashp" ] && return 0
  echo "  Возврат оболочки пользователя $TARGET_USER на $bashp..."
  if [ "$TARGET_USER" = "$(id -un)" ]; then
    if ! chsh -s "$bashp" 2>/dev/null; then
      warn "Не удалось вернуть оболочку $TARGET_USER на $bashp (сделайте вручную)."
    fi
  elif [ "$(id -u)" -ne 0 ]; then
    warn "Для смены оболочки $TARGET_USER нужны права root. Сделайте вручную: sudo chsh -s $bashp $TARGET_USER"
  else
    if ! chsh -s "$bashp" "$TARGET_USER" 2>/dev/null; then
      warn "Не удалось вернуть оболочку $TARGET_USER на $bashp (сделайте вручную)."
    fi
  fi
}

# Возврат владельцу файлов ~/.zshrc и бэкапов, если скрипт запущен от
# root ради другого пользователя (иначе перезапись делает их root-овыми).
fix_zshrc_owner() {
  if [ "$(id -u)" -ne 0 ] || [ "$TARGET_USER" = "$(id -un)" ]; then
    return 0
  fi
  chown "$TARGET_USER:" "$HOME/.zshrc" 2>/dev/null || true
  local b
  for b in "$HOME"/.zshrc.bak.*; do
    [ -e "$b" ] || continue
    chown "$TARGET_USER:" "$b" 2>/dev/null || true
  done
}

# Вырезание наших строк/блоков из ~/.zshrc (бэкап + awk-фильтр).
clean_zshrc() {
  local zrc="$HOME/.zshrc"
  [ -f "$zrc" ] || return 0
  local tmp; tmp="$(mktemp)"
  awk -v rm_omz="$RM_OMZ" -v rm_yazi="$RM_YAZI" -v rm_nvim="$RM_NVIM" -v rm_banner="$RM_EXTRA" '
    # --- p10k instant prompt (при удалении OMZ) ---
    rm_omz=="1" && /Powerlevel10k Instant Prompt/ { inprompt=1 }
    rm_omz=="1" && inprompt==1 {
      if (/if \[\[ -r .*p10k-instant-prompt/) { inprompt=2 }
      next
    }
    rm_omz=="1" && inprompt==2 {
      if (/source .*p10k-instant-prompt/) { next }
      if (/^fi$/) { inprompt=0 }
      next
    }

    # --- ядро OMZ (и оставленные комментарии из нашего шаблона) ---
    rm_omz=="1" && /export ZSH="\$HOME\/\.oh-my-zsh"/ { next }
    rm_omz=="1" && /ZSH_THEME="powerlevel10k\/powerlevel10k"/ { next }
    rm_omz=="1" && /Oh My Zsh/ { next }
    rm_omz=="1" && /source ~\/\.p10k\.zsh/ { next }
    rm_omz=="1" && /# Путь к установке Oh My Zsh\./ { next }
    rm_omz=="1" && /# Установка темы Powerlevel10k/ { next }
    rm_omz=="1" && /# Подключаемые плагины \(встроенные \+ успешно скачанные\)/ { next }
    rm_omz=="1" && /# Подключение пользовательских настроек p10k, если файл существует/ { next }
    rm_omz=="1" && /source \$ZSH\/oh-my-zsh\.sh/ { next }
    rm_omz=="1" && /^plugins=\(/ { inplugins=1; next }
    rm_omz=="1" && inplugins==1 { if ($0==")") inplugins=0; next }

    # --- блок Yazi ---
    rm_yazi=="1" && /Интеграция Yazi/ { next }
    rm_yazi=="1" && /^function y\(\) \{/ { inyazi=1; next }
    rm_yazi=="1" && inyazi==1 { if ($0=="}") inyazi=0; next }
    rm_yazi=="1" && /# Локальные бинарники пользователя \(yazi и др\.\)/ { next }
    rm_yazi=="1" && /export PATH="\$HOME\/\.local\/bin:\$PATH"/ { next }

    # --- строка PATH для Neovim ---
    rm_nvim=="1" && /# Редактор Neovim \(установлен в \/opt\)/ { next }
    rm_nvim=="1" && /export PATH="\$PATH:\/opt\/nvim-linux-x86_64\/bin"/ { next }

    # --- баннер-гайд ---
    rm_banner=="1" && /# \[the-best-terminal\] banner/ { inbanner=1; next }
    rm_banner=="1" && inbanner==1 {
      if (/^fi$/) { inbanner=0 }
      next
    }

    { print }
  ' "$zrc" > "$tmp"
  if cmp -s "$zrc" "$tmp"; then
    rm -f "$tmp"
    echo "  В ~/.zshrc не найдено наших строк — оставляем как есть."
  else
    cp "$zrc" "$zrc.bak.$(date +%Y%m%d-%H%M%S)" 2>/dev/null || true
    mv "$tmp" "$zrc"
    echo "  Из ~/.zshrc удалены наши строки (сделан бэкап)."
  fi
  fix_zshrc_owner
}

# ------------------- Выполнение -------------------

echo "=== Удаление настроек для пользователя: $TARGET_USER ($TARGET_HOME) ==="

if [ "$RM_OMZ" = "1" ]; then
  echo "--- Oh My Zsh ---"
  rm_target "$HOME/.oh-my-zsh"
  rm_target "$HOME/.p10k.zsh"
  clean_zshrc
  revert_shell
fi

if [ "$RM_YAZI" = "1" ]; then
  echo "--- Yazi ---"
  rm_target "$HOME/.local/bin/yazi"
  rm_target "$HOME/.local/bin/ya"
  clean_zshrc
fi

if [ "$RM_NVIM" = "1" ]; then
  echo "--- Neovim + AstroNvim ---"
  # Системный бинарь в /opt (нужны права root).
  if [ -d /opt/nvim-linux-x86_64 ]; then
    if [ "$(id -u)" -ne 0 ] && [ -z "$SUDO" ]; then
      warn "Нет прав на удаление /opt/nvim-linux-x86_64 — выполните от root: rm -rf /opt/nvim-linux-x86_64"
    elif $SUDO rm -rf /opt/nvim-linux-x86_64; then
      echo "  Удалено: /opt/nvim-linux-x86_64"
    else
      warn "Не удалось удалить /opt/nvim-linux-x86_64"
    fi
  fi
  rm_target "$HOME/.config/nvim"
  rm_target "$HOME/.local/share/nvim"
  rm_target "$HOME/.local/state/nvim"
  rm_target "$HOME/.cache/nvim"
  rm_target "$HOME/.local/share/nvim/site/spell"
  rm_target "$HOME/.local/bin/win32yank.exe"
  clean_zshrc
  # Пакетные зависимости, которые ставил install_zsh.sh (базовые zsh/git/curl не трогаем).
  echo "  Удаление пакетных зависимостей Neovim (ripgrep/build-essential/xclip/wl-clipboard)..."
  if ! $SUDO apt remove -y ripgrep build-essential xclip wl-clipboard > /dev/null 2>&1; then
    warn "Не удалось удалить пакетные зависимости Neovim (ripgrep/build-essential/xclip/wl-clipboard)."
  fi
fi

if [ "$RM_EXTRA" = "1" ]; then
  echo "--- Дополнения (nano, баннер) ---"
  rm_target "$HOME/.nanorc"
  clean_zshrc
fi

if [ "$RM_HERDR" = "1" ]; then
  echo "--- herdr ---"
  if command -v herdr > /dev/null 2>&1; then
    HERDR_BIN="$(command -v herdr)"
    rm_target "$HERDR_BIN"
    echo "  Удалён бинарник herdr: $HERDR_BIN"
  fi
  rm_target "$HOME/.herdr"
  rm_target "$HOME/.config/herdr"
fi

if [ "$RM_OPENCODE" = "1" ]; then
  echo "--- opencode ---"
  if command -v opencode > /dev/null 2>&1; then
    OPENCODE_BIN="$(command -v opencode)"
    rm_target "$OPENCODE_BIN"
    echo "  Удалён бинарник opencode: $OPENCODE_BIN"
  fi
  rm_target "$HOME/.opencode"
  rm_target "$HOME/.config/opencode"
fi

echo ""
echo "Готово. Не забудьте перезапустить терминал или выйти из zsh-сессии."
print_error_report
exit 0
