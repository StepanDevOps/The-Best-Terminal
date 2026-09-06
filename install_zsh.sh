#!/bin/bash

# =================================================================
#  The-Best-Terminal — настройка терминала Zsh + Oh My Zsh (+ p10k)
#  Опционально (интерактивные вопросы): nano, yazi, Neovim + AstroNvim.
#  В составе Neovim настраиваются:
#    - буфер обмена: WSL (win32yank.exe), SSH (OSC52), локально
#      (xclip/wl-clipboard);
#    - проверка орфографии en+ru с переключением <Пробел> u s;
#    - хоткеи на русской раскладке (langmapper.nvim): Ctrl+Ы = Ctrl+S.
#
#  Скрипт ИДЕМПОТЕНТЕН: его можно безопасно запускать повторно
#  на системе, где уже работала предыдущая версия.
#    - существующие Oh My Zsh/zsh не переустанавливаются;
#    - перезапись ~/.zshrc — только с явного согласия (Enter = Нет);
#    - строки в .zshrc/.nanorc не дублируются;
#    - плагины/тема не перекачиваются, если каталоги уже есть;
#    - Neovim перекачивается только когда версия в /opt устарела.
#
#  НАСТРОЙКА ТОЛЬКО ДЛЯ ЦЕЛЕВОГО ПОЛЬЗОВАТЕЛЯ:
#    - по умолчанию настраивается тот, кто запустил скрипт;
#    - при запуске от root цель = SUDO_USER, иначе нужен --user <user>;
#    - оболочка root (и других пользователей) НЕ меняется на zsh,
#      явный --user root допускается для однопользовательских контейнеров
#      и требует интерактивного подтверждения (в NONINTERACTIVE нужен
#      FORCE_ROOT=1, иначе настройка root пропускается);
#    - баннер-гайд пишется в ~/.zshrc цели, глобальный /etc/motd не трогаем.
#
#  Примеры запуска:
#    bash install_zsh.sh                 # от имени нужного пользователя
#    sudo -u user bash install_zsh.sh    # от root ради пользователя user
#    sudo bash install_zsh.sh --user user
#
#  Работает и от root, и от обычного пользователя.
#  Критические ошибки прерывают установку и попадают в итоговый отчёт;
#  некритичные собираются и выводятся списком в конце работы скрипта.
# =================================================================

set -e

# Режим без вопросов (CI/тесты): все вопросы принимают ответ по умолчанию
NONINTERACTIVE="${NONINTERACTIVE:-0}"
# Принудительный выбор режима перезаписи ~/.zshrc (для CI/тестов):
#   auto (по умолчанию) — спросить пользователя; 1 — перезаписать; 0 — сохранить
ZSHRC_OVERWRITE="${ZSHRC_OVERWRITE:-auto}"
# Принудительное решение по Neovim (для CI/тестов):
#   auto (по умолчанию) — спросить пользователя; 1 — установить; 0 — пропустить
NVIM_INSTALL="${NVIM_INSTALL:-auto}"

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
    echo " Во время установки возникли ошибки:"
    local i=1
    for msg in "${ERRORS[@]}"; do
      echo "   $i) $msg"
      i=$((i + 1))
    done
    if [ "${CRIT_OCCURRED:-0}" = "1" ]; then
      echo " Установка ПРЕРВАНА из-за критической ошибки (см. выше)."
    else
      echo " Установка в целом завершена, но перечисленное могло не настроиться."
    fi
  fi
  echo "======================================================="
}

die() {
  echo "" >&2
  echo "[X] КРИТИЧЕСКАЯ ОШИБКА: установка прервана." >&2
  echo "    Причина: $*" >&2
  # Критическая ошибка должна попасть в итоговый отчёт, иначе в конце
  # напечатается ложное «Ошибок не обнаружено» при наличии сбоя выше.
  ERRORS+=("КРИТИЧЕСКАЯ ОШИБКА (установка прервана): $*")
  CRIT_OCCURRED=1
  print_error_report
  exit 1
}

# ------------------- Права доступа -------------------
# От root команды выполняются напрямую, от пользователя — через sudo.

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
# Настраиваем оболочку и пользовательские конфиги (Oh My Zsh, ~/.zshrc,
# Neovim, yazi…) ТОЛЬКО для целевого пользователя. По умолчанию это тот,
# кто запустил скрипт. При запуске от root (в т.ч. через sudo) целью
# считается SUDO_USER; если он не задан — требуем явный --user <user>,
# чтобы случайно не перенастроить и не сломать оболочку root.
# Явный --user root допускается (однопользовательские контейнеры).
TARGET_USER=""
INSTALL_USER="${INSTALL_USER:-}"

# Разбор аргументов: --user <имя> или --user=<имя>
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
      sudo -u <пользователь> bash install_zsh.sh
      bash install_zsh.sh --user <пользователь>
      INSTALL_USER=root bash -c \"\$(curl -sSL …/install_zsh.sh)\"   # настройка самого root
    (для настройки root интерактивно потребуется подтверждение)"
    fi
  else
    TARGET_USER="$(id -un)"
  fi
  TARGET_HOME="$(getent passwd "$TARGET_USER" 2>/dev/null | cut -d: -f6)"
  if [ -z "$TARGET_HOME" ] || [ ! -d "$TARGET_HOME" ]; then
    die "Не удалось определить домашний каталог для пользователя '$TARGET_USER'."
  fi
  # Все пользовательские артефакты пишем в домашний каталог цели, даже
  # если скрипт запущен от root (иначе всё попадёт в /root).
  HOME="$TARGET_HOME"
  export HOME
}
resolve_target

# ------------------- Интерактивность -------------------
# Частый случай поломки: запуск через "curl ... | bash" — stdin занят самим
# скриптом, и read будет читать его текст. Пробуем переподключиться к терминалу.

if [ "$NONINTERACTIVE" != "1" ] && [ ! -t 0 ]; then
  if ! exec 0< /dev/tty 2> /dev/null; then
    die "Не найден интерактивный терминал (запуск через пайп?). Скачайте скрипт и запустите файлом: bash install_zsh.sh"
  fi
fi

# Вопрос с ответом по умолчанию "Да": Enter или y/д => Да, n/н => Нет.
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

# Вопрос с ответом по умолчанию "Нет": Enter => Нет, y/д => Да.
agree_no() {
  if [ "$NONINTERACTIVE" = "1" ]; then
    echo "  (неинтерактивный режим: \"$1\" -> нет)"
    return 1
  fi
  local reply
  read -rp "$1 [y/N]: " reply
  case "$reply" in
    y|Y|д|Д|yes|YES|Yes|да|Да|ДА) return 0 ;;
    *) return 1 ;;
  esac
}

# Подтверждение, если целью оказался root (защита от случайной настройки root).
confirm_root_target() {
  if [ "$TARGET_USER" != "root" ]; then
    return 0
  fi
  if [ "$NONINTERACTIVE" = "1" ]; then
    if [ "${FORCE_ROOT:-0}" = "1" ]; then
      echo "  (неинтерактивный режим: настройка root разрешена через FORCE_ROOT=1)"
      return 0
    fi
    echo "  [!] Целевой пользователь — root, но NONINTERACTIVE=1 и FORCE_ROOT не задан." >&2
    echo "      Настройка root пропущена. Принудительно: FORCE_ROOT=1 bash install_zsh.sh --user root" >&2
    exit 0
  fi
  if agree_no "ВНИМАНИЕ: целевой пользователь — root. Будут изменены оболочка и конфиги root. Продолжить?"; then
    echo "  Настройка root подтверждена."
  else
    echo "  Настройка root отменена пользователем. Выход."
    exit 0
  fi
}
confirm_root_target

# Повтор команды при разовых сетевых сбоях: retry <число_попыток> <команда...>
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

# Резервная копия файла с меткой времени: backup_file <файл>
backup_file() {
  local ts
  ts="$(date +%Y%m%d-%H%M%S)"
  cp "$1" "$1.bak.$ts" || warn "Не удалось создать бэкап $1 — файл будет изменён без копии."
}

# Возврат прав владельцу на созданные файлы/каталоги в его домашнем
# каталоге. Нужно, когда скрипт запущен от root ради другого
# пользователя: тогда git/curl/mkdir создают root-овые файлы, и цель
# не сможет их редактировать. При запуске от самого целевого
# пользователя ничего не делаем.
fix_owner() {
  if [ "$(id -u)" -ne 0 ]; then
    return 0
  fi
  if [ "$TARGET_USER" = "$(id -un)" ]; then
    return 0
  fi
  local paths=(
    "$TARGET_HOME/.oh-my-zsh"
    "$TARGET_HOME/.zshrc"
    "$TARGET_HOME/.zshrc.bak."*
    "$TARGET_HOME/.p10k.zsh"
    "$TARGET_HOME/.nanorc"
    "$TARGET_HOME/.local/bin"
    "$TARGET_HOME/.local/share/nvim"
    "$TARGET_HOME/.local/state/nvim"
    "$TARGET_HOME/.cache/nvim"
    "$TARGET_HOME/.config/nvim"
  )
  local p
  for p in "${paths[@]}"; do
    [ -e "$p" ] || continue
    chown -R --no-dereference "$TARGET_USER:" "$p" 2>/dev/null \
      || warn "Не удалось выставить владельца $TARGET_USER для $p."
  done
  # Родительские каталоги .local/.config тоже могли быть созданы root'ом;
  # иначе целевой пользователь не сможет создавать в них новые записи.
  for p in "$TARGET_HOME/.local" "$TARGET_HOME/.config"; do
    if [ -d "$p" ]; then
      chown "$TARGET_USER:" "$p" 2>/dev/null || true
    fi
  done
}

# Баннер-гайд (шрифт, команды zsh/nvim/yazi) выводится ТОЛЬКО в
# интерактивных zsh-сессиях целевого пользователя — в его ~/.zshrc.
# Глобальный /etc/motd не трогаем, чтобы root/user2 не видели zsh-гайд.
ensure_banner() {
  local zrc="$ZSHRC"
  [ -f "$zrc" ] || return 0
  grep -qF '# [the-best-terminal] banner' "$zrc" 2>/dev/null && return 0
  # Баннер помещаем В САМОЕ НАЧАЛО файла — ДО преамбулы instant prompt p10k.
  # Вывод до преамбулы не попадает в окно инициализации p10k, поэтому
  # предупреждение «Console output during zsh initialization» не появляется.
  local tmp; tmp="$(mktemp)"
  {
    echo '# [the-best-terminal] banner (показывается только в интерактивных zsh-сессиях)'
    echo 'if [[ -o interactive ]]; then'
    echo '  print ""'
    echo '  print "================================================================="'
    echo '  print "  ВНИМАНИЕ: если не установлен шрифт, иконки в терминале Zsh"'
    echo '  print "  могут отображаться неправильно! Скачайте MesloLGS NF:"'
    echo '  print "  https://github.com/romkatv/powerlevel10k/blob/master/font.md"'
    echo '  print ""'
    echo '  print "  ГАЙД: zsh — войти в терминал; p10k configure — вид темы;"'
    echo '  print "  nvim — редактор (проверка орфографии en+ru: <Пробел>us,"'
    echo '  print "  хоткеи на русской раскладке через langmapper.nvim);"'
    echo '  print "  y (yazi) — файловый менеджер."'
    echo '  print "================================================================="'
    echo 'fi'
    echo ''
    cat "$zrc"
  } > "$tmp"
  mv "$tmp" "$zrc"
  echo "Баннер-гайд добавлен в начало $zrc (показывается только для пользователя $TARGET_USER)."
}

echo "=== 1. Обновление пакетов и установка Zsh, Git, Curl, Unzip ==="
$SUDO apt update || die "'apt update' завершился с ошибкой — проверьте сеть и репозитории."
if ! $SUDO apt install -y zsh git curl unzip; then
  die "Не удалось установить базовые пакеты (zsh/git/curl/unzip) — продолжение невозможно."
fi
command -v zsh > /dev/null || die "zsh не появился в системе после установки."

echo "=== 2. Проверка существующей установки ==="
OMZ_PRESENT=0
if [ -d "$HOME/.oh-my-zsh" ]; then
  OMZ_PRESENT=1
fi
REGEN=1       # полная генерация ~/.zshrc или точечные дополнения
THEME_WANT=1  # делать ли Powerlevel10k темой по умолчанию
if [ "$OMZ_PRESENT" = "1" ]; then
  echo "Обнаружена существующая установка Oh My Zsh — переустанавливать её не будем."
  if [ ! -f "$HOME/.zshrc" ]; then
    echo "$HOME/.zshrc отсутствует — конфигурация будет создана заново."
  elif [ "$ZSHRC_OVERWRITE" = "1" ]; then
    echo "$HOME/.zshrc будет перезаписан (задано переменной ZSHRC_OVERWRITE=1)."
  elif [ "$ZSHRC_OVERWRITE" = "0" ]; then
    REGEN=0
    echo "$HOME/.zshrc сохраняем (задано переменной ZSHRC_OVERWRITE=0)."
  else
    if agree_no "Найден существующий ~/.zshrc. Перезаписать его сгенерированной конфигурацией?"; then
      if agree "Сделать Powerlevel10k темой по умолчанию в новой конфигурации?"; then
        THEME_WANT=1
      else
        THEME_WANT=0
      fi
    else
      REGEN=0
      echo "Хорошо: ~/.zshrc не трогаем, при необходимости добавим только недостающие строки."
    fi
  fi
else
  echo "Существующая установка не найдена — будет выполнена чистая настройка."
fi

echo "=== 3. Установка Oh My Zsh (тихий режим) ==="
# Важно: в окружении zsh уже может быть экспортирована переменная ZSH,
# указывающая на чужую папку — принудительно задаём целевую директорию.
export ZSH="$HOME/.oh-my-zsh"
if [ "$OMZ_PRESENT" = "1" ]; then
  echo "Используем существующую установку: $ZSH"
else
  OMZ_OK=0
  for OMZ_ATTEMPT in 1 2; do
    OMZ_INSTALLER="$(curl -fsSL --retry 2 https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" \
      || { echo "  Не удалось скачать установщик Oh My Zsh (попытка $OMZ_ATTEMPT/2)." >&2; continue; }
    # KEEP_ZSHRC=yes: не даём установщику создавать свой шаблонный .zshrc —
    # конфигурацией управляем только мы (генерация или точечные дополнения).
    if RUNZSH=no KEEP_ZSHRC=yes sh -c "$OMZ_INSTALLER" "" --unattended && [ -d "$HOME/.oh-my-zsh" ]; then
      OMZ_OK=1
      break
    fi
    echo "  Установка Oh My Zsh не удалась (попытка $OMZ_ATTEMPT/2), пробую ещё раз..." >&2
  done
  if [ "$OMZ_OK" -ne 1 ]; then
    die "Oh My Zsh так и не установился после 2 попыток. Без него настройка Zsh невозможна."
  fi
  # Установщик omz при чистой установке всегда создаёт свой шаблонный ~/.zshrc.
  # Наша конфигурация генерируется позже (шаг 10), поэтому шаблон не нужен —
  # удаляем только его (по характерной первой строке), чужие файлы не трогаем.
  if grep -q 'If you come from bash' "$HOME/.zshrc" 2>/dev/null; then
    rm -f "$HOME/.zshrc"
  fi
fi
ZSH_CUSTOM="$HOME/.oh-my-zsh/custom"

echo "=== 4. Тема Powerlevel10k ==="
P10K_DIR="$ZSH_CUSTOM/themes/powerlevel10k"
P10K_OK=0
if [ "$THEME_WANT" != "1" ]; then
  echo "Тема Powerlevel10k не запрошена — пропускаем."
elif [ -d "$P10K_DIR" ]; then
  P10K_OK=1
  echo "Тема уже установлена — не перекачиваем."
elif retry 3 git clone --depth=1 https://github.com/romkatv/powerlevel10k.git "$P10K_DIR"; then
  P10K_OK=1
else
  warn "Тема Powerlevel10k не скачалась — zsh будет использовать стандартную тему omz."
fi

echo "=== 5. Плагины автодополнения и подсветки ==="
PLUGIN_LINES=""
install_plugin() {
  # $1 — имя плагина, $2 — URL. Уже скачанный плагин подключаем без перекачивания,
  # успешно скачанный попадёт в .zshrc.
  local dir="$ZSH_CUSTOM/plugins/$1"
  if [ -d "$dir" ]; then
    echo "Плагин '$1' уже установлен — не перекачиваем."
  elif retry 3 git clone --depth=1 "$2" "$dir"; then
    :
  else
    warn "Плагин '$1' не скачался — он не будет добавлен в .zshrc."
    return 0
  fi
  PLUGIN_LINES+="    $1"$'\n'
}
install_plugin zsh-autosuggestions https://github.com/zsh-users/zsh-autosuggestions
install_plugin zsh-syntax-highlighting https://github.com/zsh-users/zsh-syntax-highlighting.git

echo "=== 6. Смена командной оболочки по умолчанию на Zsh ==="
ZSH_PATH="$(command -v zsh)"
CUR_SHELL="$(getent passwd "$TARGET_USER" 2>/dev/null | cut -d: -f7)"
if [ -z "$CUR_SHELL" ]; then
  CUR_SHELL="$(grep "^$TARGET_USER:" /etc/passwd | cut -d: -f7)"
fi
if [ "$CUR_SHELL" = "$ZSH_PATH" ]; then
  echo "Оболочка по умолчанию для $TARGET_USER уже zsh — пропускаем."
elif [ "$TARGET_USER" = "$(id -un)" ]; then
  # Меняем собственную оболочку (скрипт запущен от целевого пользователя).
  set +e
  chsh -s "$ZSH_PATH"
  CHSH_STATUS=$?
  set -e
  if [ "$CHSH_STATUS" -ne 0 ]; then
    warn "Не удалось сменить оболочку для $TARGET_USER через chsh (код $CHSH_STATUS). Выполните вручную: chsh -s $ZSH_PATH или войдите командой 'zsh'."
  else
    echo "Оболочка по умолчанию для $TARGET_USER изменена на zsh."
  fi
else
  # Скрипт запущен от root/другого пользователя — меняем shell цели.
  if [ "$(id -u)" -ne 0 ]; then
    warn "Для смены оболочки пользователя $TARGET_USER нужны права root. Пропускаем (выполните вручную: sudo chsh -s $ZSH_PATH $TARGET_USER)."
  else
    set +e
    chsh -s "$ZSH_PATH" "$TARGET_USER"
    CHSH_STATUS=$?
    set -e
    if [ "$CHSH_STATUS" -ne 0 ]; then
      warn "Не удалось сменить оболочку для $TARGET_USER через chsh (код $CHSH_STATUS). Выполните вручную: sudo chsh -s $ZSH_PATH $TARGET_USER."
    else
      echo "Оболочка по умолчанию для $TARGET_USER изменена на zsh (root/user2 остаются на bash)."
    fi
  fi
fi

echo "=== 7. Баннер-гайд (в ~/.zshrc целевого пользователя) ==="
# Глобальный /etc/motd больше не трогаем: zsh-гайд должен видеть только
# целевой пользователь в своей zsh-сессии, а root/user2 — нет. Сам баннер
# дописывается в конце, после того как ~/.zshrc сформирован (шаги 10/11).

echo "=== 8. Настройка редактора Nano (~/.nanorc) ==="
NANO_TMP="$(mktemp)"
cat << 'EOF' > "$NANO_TMP"
set linenumbers
# set mouse
set softwrap
set autoindent
set tabsize 4
set tabstospaces
include "/usr/share/nano/*.nanorc"
EOF
if [ -f "$HOME/.nanorc" ] && cmp -s "$HOME/.nanorc" "$NANO_TMP"; then
  echo "$HOME/.nanorc уже настроен точно так же — пропускаем."
  rm -f "$NANO_TMP"
elif ! agree "Улучшить конфигурацию nano (~/.nanorc)?"; then
  echo "Пропускаем настройку nano."
  rm -f "$NANO_TMP"
else
  if [ -f "$HOME/.nanorc" ]; then
    backup_file "$HOME/.nanorc"
  fi
  if mv "$NANO_TMP" "$HOME/.nanorc"; then
    chmod 644 "$HOME/.nanorc"
  else
    warn "Не удалось записать ~/.nanorc."
    rm -f "$NANO_TMP"
  fi
fi

echo "=== 9. Файловый менеджер Yazi ==="
YAZI_OK=0
ARCH="$(uname -m)"
if [ "$ARCH" != "x86_64" ]; then
  warn "Yazi пропущен: архитектура $ARCH не поддерживается автоматической установкой (нужен x86_64)."
elif [ -x "$HOME/.local/bin/yazi" ]; then
  YAZI_OK=1
  echo "Yazi уже установлен в ~/.local/bin — пропускаем загрузку."
elif ! agree "Установить файловый менеджер yazi (бинарник с GitHub)?"; then
  echo "Пропускаем установку yazi."
else
  Y_TMP="$(mktemp -d)"
  Y_URL="https://github.com/sxyazi/yazi/releases/latest/download/yazi-x86_64-unknown-linux-gnu.zip"
  if curl -fSL --retry 3 --retry-delay 2 -o "$Y_TMP/yazi.zip" "$Y_URL" \
     && unzip -oq "$Y_TMP/yazi.zip" -d "$Y_TMP" \
     && [ -x "$Y_TMP/yazi-x86_64-unknown-linux-gnu/yazi" ]
  then
    mkdir -p "$HOME/.local/bin"
    cp "$Y_TMP/yazi-x86_64-unknown-linux-gnu/yazi" \
       "$Y_TMP/yazi-x86_64-unknown-linux-gnu/ya" \
       "$HOME/.local/bin/"
    YAZI_OK=1
    echo "Yazi установлен в ~/.local/bin."
  else
    warn "Не удалось скачать/распаковать yazi — файловый менеджер не установлен."
  fi
  rm -rf "$Y_TMP"
fi

echo "=== 10. Применение изменений к ~/.zshrc ==="
ZSHRC="$HOME/.zshrc"

append_y_block() {
  cat << 'EOF' >> "$ZSHRC"

# Интеграция Yazi (автоматический cd при выходе)
function y() {
        local tmp cwd; tmp="$(mktemp -t "yazi-cwd.XXXXXX")"
        command yazi "$@" --cwd-file="$tmp"
        IFS= read -r -d '' cwd < "$tmp"
        [ "$cwd" != "$PWD" ] && [ -d "$cwd" ] && builtin cd -- "$cwd" || builtin true
        command rm -f -- "$tmp"
}
EOF
}

if [ "$REGEN" = "1" ]; then
  # Полная генерация. Бэкап — непосредственно перед изменением.
  if [ -f "$ZSHRC" ]; then
    backup_file "$ZSHRC"
  fi
  cat << 'EOF' > "$ZSHRC"
# Включение Powerlevel10k Instant Prompt. Должно быть до загрузки OMZ.
if [[ -r "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh" ]]; then
  source "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh"
fi

# Путь к установке Oh My Zsh.
export ZSH="$HOME/.oh-my-zsh"

EOF

  if [ "$THEME_WANT" = "1" ] && [ "$P10K_OK" = "1" ]; then
    cat << 'EOF' >> "$ZSHRC"
# Установка темы Powerlevel10k
ZSH_THEME="powerlevel10k/powerlevel10k"

EOF
  fi

  {
    cat << 'EOF'
# Подключаемые плагины (встроенные + успешно скачанные)
plugins=(
    git
    z
EOF
    printf '%s' "$PLUGIN_LINES"
    cat << 'EOF'
)

# Загрузка Oh My Zsh
source $ZSH/oh-my-zsh.sh

# Локальные бинарники пользователя (yazi и др.)
export PATH="$HOME/.local/bin:$PATH"

# Подключение пользовательских настроек p10k, если файл существует
[[ ! -f ~/.p10k.zsh ]] || source ~/.p10k.zsh
EOF
  } >> "$ZSHRC"

  if [ "$YAZI_OK" = "1" ]; then
    append_y_block
  fi
  echo "$HOME/.zshrc сгенерирован заново."
else
  # Сохраняем существующий конфиг: добавляем только то, чего не хватает.
  NEED_PATH=0
  NEED_Y=0
  # Ищем литеральную строку с $HOME — раскрытие переменной здесь не нужно.
  # shellcheck disable=SC2016
  if ! grep -qF 'export PATH="$HOME/.local/bin:$PATH"' "$ZSHRC"; then
    NEED_PATH=1
  fi
  if [ "$YAZI_OK" = "1" ] && ! grep -qF 'function y()' "$ZSHRC"; then
    NEED_Y=1
  fi
  if [ "$NEED_PATH" = "0" ] && [ "$NEED_Y" = "0" ]; then
    echo "$HOME/.zshrc уже содержит все нужные строки — оставляем как есть."
  else
    backup_file "$ZSHRC"
    if [ "$NEED_PATH" = "1" ]; then
      cat << 'EOF' >> "$ZSHRC"

# Локальные бинарники пользователя (yazi и др.)
export PATH="$HOME/.local/bin:$PATH"
EOF
      echo "Добавлена строка PATH (~/.local/bin)."
    fi
    if [ "$NEED_Y" = "1" ]; then
      append_y_block
      echo "Добавлена функция y() (интеграция yazi)."
    fi
  fi
fi

echo "=== 11. Установка Neovim + AstroNvim ==="
NVIM_OK=0
NVIM_EXTRAS_OK=0
DO_NVIM=0
if [ "$NVIM_INSTALL" = "1" ]; then
  DO_NVIM=1
elif [ "$NVIM_INSTALL" = "0" ]; then
  echo "Пропускаем установку Neovim (задано переменной NVIM_INSTALL=0)."
elif agree "Хотите установить neovim + AstroNVim?"; then
  DO_NVIM=1
else
  echo "Пропускаем установку Neovim."
fi

if [ "$DO_NVIM" = "1" ]; then
  # 11.1 Рекомендуемые зависимости: поиск в telescope (ripgrep), компиляция
  # парсеров treesitter (build-essential), буфер обмена локального Linux
  # (xclip — X11, wl-clipboard — Wayland).
  if ! $SUDO apt install -y ripgrep build-essential xclip wl-clipboard; then
    warn "Не удалось установить зависимости Neovim (ripgrep/build-essential/xclip/wl-clipboard) — редактор установится, но часть функций (поиск, буфер обмена, компиляция парсеров) может не работать."
  fi

  # 11.2 Старый nvim из apt мог остаться от предыдущих попыток — убираем тихо:
  # пакеты могли никогда и не быть установлены, статус не важен.
  set +e
  $SUDO apt remove -y nvim neovim > /dev/null 2>&1
  set -e

  # 11.3 Свежий релиз Neovim с GitHub в /opt. Идемпотентность с оптимизацией:
  # установленная версия сверяется с последним релизом на GitHub, и при
  # совпадении скачивание/распаковка полностью пропускаются.
  NVIM_CURRENT_TAG=""
  if [ -x /opt/nvim-linux-x86_64/bin/nvim ]; then
    NVIM_CURRENT_TAG="$(/opt/nvim-linux-x86_64/bin/nvim --version 2>/dev/null | sed -n '1s/^NVIM \(v[0-9][^ ]*\).*$/\1/p')"
  fi
  # При сбое API тег остаётся пустым — тогда работаем по-старому (скачиваем).
  NVIM_LATEST_TAG="$(curl -fsSL --retry 2 https://api.github.com/repos/neovim/neovim/releases/latest 2>/dev/null \
    | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
  if [ -n "$NVIM_CURRENT_TAG" ] && [ -n "$NVIM_LATEST_TAG" ] && [ "$NVIM_CURRENT_TAG" = "$NVIM_LATEST_TAG" ]; then
    NVIM_OK=1
    echo "Neovim $NVIM_CURRENT_TAG уже установлен в /opt и актуален — обновление не требуется."
  else
    N_TMP="$(mktemp -d)"
    N_URL="https://github.com/neovim/neovim/releases/latest/download/nvim-linux-x86_64.tar.gz"
    if [ "$(uname -m)" != "x86_64" ]; then
      warn "Neovim пропущен: архитектура $(uname -m) не поддерживается автоматической установкой (нужен x86_64)."
    elif curl -fSL --retry 3 --retry-delay 2 -o "$N_TMP/nvim.tar.gz" "$N_URL" && [ -s "$N_TMP/nvim.tar.gz" ]; then
      if $SUDO rm -rf /opt/nvim-linux-x86_64 \
         && $SUDO tar -C /opt -xzf "$N_TMP/nvim.tar.gz" \
         && [ -x /opt/nvim-linux-x86_64/bin/nvim ]
      then
        NVIM_OK=1
        echo "Neovim установлен/обновлён: /opt/nvim-linux-x86_64 ($(/opt/nvim-linux-x86_64/bin/nvim --version | head -n 1))."
      else
        warn "Не удалось распаковать Neovim в /opt — редактор не установлен."
      fi
    else
      warn "Не удалось скачать тарбол Neovim с GitHub."
    fi
    rm -rf "$N_TMP"
  fi

  if [ "$NVIM_OK" != "1" ]; then
    echo "AstroNvim пропущен: нет рабочего Neovim."
  else
    # 11.4 Бэкапы конфигурации и данных nvim — непосредственно перед заменой.
    backup_dir_if_exists() {
      local d="$1" ts
      if [ -d "$d" ]; then
        ts="$(date +%Y%m%d-%H%M%S)"
        mv "$d" "$d.bak.$ts" || { warn "Не удалось забэкапить $d."; return 1; }
      fi
    }

    # 11.5 Локальные дополнения Neovim: файл настроек в шаблоне, словари
    # орфографии en+ru, win32yank.exe под WSL. Вызывается ТОЛЬКО после
    # развёртывания чистого шаблона AstroNvim (чужие конфиги не трогаем).
    deploy_nvim_extras() {
      local extras_dir="$HOME/.config/nvim/lua/plugins"
      local extras_file="$extras_dir/zz-local-extras.lua"
      local extras_tmp
      extras_tmp="$(mktemp)"
      cat << 'LUAEOF' > "$extras_tmp"
-- =================================================================
-- [the-best-terminal] Локальные дополнения к конфигурации Neovim.
-- Файл создан автоматически скриптом install_zsh.sh.
-- Можно свободно редактировать вручную: при повторных запусках
-- скрипт перезаписывает файл только вместе с заменой шаблона
-- AstroNvim.
--
-- Содержимое:
--   1. Буфер обмена: WSL -> win32yank.exe, SSH -> OSC52,
--      локально -> автодетект Neovim (xclip/wl-clipboard/xsel)
--   2. Проверка орфографии en+ru (переключение: <Пробел>u s)
--   3. Хоткеи на русской раскладке (langmapper.nvim):
--      Ctrl+Ы работает как Ctrl+S, <Лидер>фф как <Leader>ff и т.д.
--   4. Визуализация отступов (indent-blankline.nvim)
-- =================================================================

-- Лидер задаём заранее: он нужен langmapper'у до загрузки остальных плагинов
-- (значения совпадают с дефолтами AstroNvim).
vim.g.mapleader = " "
vim.g.maplocalleader = ","

---------------------------------------------------------------------
-- 1. Буфер обмена
---------------------------------------------------------------------
local uname_release = vim.uv.os_uname().release or ""
local is_wsl = (vim.env.WSL_DISTRO_NAME ~= nil and vim.env.WSL_DISTRO_NAME ~= "")
  or uname_release:lower():find("microsoft") ~= nil

local function is_ssh()
  local conn = vim.env.SSH_CONNECTION
  return conn ~= nil and conn ~= ""
end

if is_wsl then
  if vim.fn.executable("win32yank.exe") == 1 then
    vim.g.clipboard = {
      name = "win32yank",
      copy = { ["+"] = "win32yank.exe -i --crlf", ["*"] = "win32yank.exe -i --crlf" },
      paste = { ["+"] = "win32yank.exe -o --lf", ["*"] = "win32yank.exe -o --lf" },
      cache_enabled = 0,
    }
  else
    vim.notify_once("win32yank.exe не найден в PATH — буфер обмена WSL не настроен", vim.log.levels.WARN)
  end
elseif is_ssh() then
  -- Буфер обмена через OSC52: текст кодируется в base64 и отправляется
  -- терминалу escape-последовательностью; терминал кладёт его в свой
  -- локальный буфер. Работает поверх SSH без X-форвардинга.
  -- Требуется поддержка OSC52 в терминале (Windows Terminal, kitty,
  -- WezTerm, Alacritty, iTerm2...). Для tmux включите: set -g set-clipboard on
  local ok_osc52, osc52 = pcall(require, "vim.ui.clipboard.osc52")
  if ok_osc52 then -- встроенный провайдер (Neovim >= 0.12), с поддержкой вставки
    vim.g.clipboard = {
      name = "OSC 52",
      copy = { ["+"] = osc52.copy("+"), ["*"] = osc52.copy("*") },
      paste = { ["+"] = osc52.paste("+"), ["*"] = osc52.paste("*") },
    }
  else
    -- Резервная реализация: только копирование (вставку через OSC52
    -- поддерживают немногие терминалы)
    local function osc52_copy(lines)
      local encoded = vim.base64.encode(table.concat(lines, "\n"))
      while #encoded > 0 do
        io.stderr:write("\27]52;c;", encoded:sub(1, 1800))
        encoded = encoded:sub(1801)
      end
      io.stderr:write("\7") -- BEL завершает последовательность
    end
    vim.g.clipboard = {
      name = "OSC 52",
      copy = { ["+"] = osc52_copy, ["*"] = osc52_copy },
      paste = { ["+"] = function() return {} end, ["*"] = function() return {} end },
    }
  end
end
-- Иначе ничего не переопределяем: Neovim сам найдёт xclip/wl-clipboard/xsel.

---------------------------------------------------------------------
-- 2. Проверка орфографии (en + ru). Словари предзагружены скриптом
-- в ~/.local/share/nvim/site/spell
---------------------------------------------------------------------
vim.opt.spell = true
vim.opt.spelllang = { "en", "ru" }

-- Переключение проверки орфографии
vim.keymap.set("n", "<Leader>us", function()
  vim.opt.spell:invert()
  vim.notify("Проверка орфографии: " .. (vim.opt.spell:get() and "включена" or "выключена"))
end, { desc = "Toggle spell checking (en+ru)", silent = true })

---------------------------------------------------------------------
-- 3. Русская раскладка хоткеев
---------------------------------------------------------------------
return {
  {
    "Wansmer/langmapper.nvim",
    lazy = false,
    priority = 10000, -- грузится раньше других стартовых плагинов и «оборачивает»
                      -- vim.keymap.set: все маппинги, зарегистрированные после него
                      -- (весь AstroNvim и лениво загружаемые плагины), автоматически
                      -- получают кириллические дубли. Дефолтный конфиг langmapper уже
                      -- содержит раскладку ЙЦУКЕН ("ru").
    config = function()
      local function escape(str)
        return vim.fn.escape(str, [[;,."|\]])
      end

      -- ЙЦУКЕН -> QWERTY для одиночных команд нормального режима
      -- (движения hjkl/w/b/e, :, /, ? и т.п.), см. :h langmap
      local en       = [[`qwertyuiop[]asdfghjkl;'zxcvbnm]]
      local ru       = [[ёйцукенгшщзхъфывапролджэячсмить]]
      local en_shift = [[~QWERTYUIOP{}ASDFGHJKL:"ZXCVBNM<>]]
      local ru_shift = [[ËЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЖЭЯЧСМИТЬБЮ]]

      vim.opt.langmap = vim.fn.join({
        escape(ru_shift) .. ";" .. escape(en_shift),
        escape(ru) .. ";" .. escape(en),
      }, ",")

      require("langmapper").setup({})

      -- Страховка: перевести маппинги, зарегистрированные до загрузки
      -- langmapper (встроенные vimscript-плагины вроде netrw и т.п.)
      vim.api.nvim_create_autocmd("User", {
        pattern = "VeryLazy",
        callback = function()
          require("langmapper").automapping({ global = true, buffer = false })
        end,
      })
    end,
  },
  {
    "lukas-reineke/indent-blankline.nvim",
    main = "ibl",
    opts = {},
  },
}
LUAEOF
      if ! mkdir -p "$extras_dir"; then
        warn "Не удалось создать каталог $extras_dir — дополнения Neovim не записаны."
        rm -f "$extras_tmp"
        return 0
      fi
      if [ -f "$extras_file" ] && cmp -s "$extras_file" "$extras_tmp"; then
        rm -f "$extras_tmp"
        echo "Дополнения Neovim ($extras_file) уже актуальны."
      elif mv "$extras_tmp" "$extras_file" && chmod 644 "$extras_file"; then
        echo "Записаны дополнения Neovim: $extras_file (буфер обмена, орфография en+ru, русская раскладка)."
      else
        warn "Не удалось записать $extras_file."
        rm -f "$extras_tmp"
        return 0
      fi
      NVIM_EXTRAS_OK=1

      # Словари орфографии — чтобы nvim не предлагал скачивание при первом
      # использовании проверки правописания. ru-словаря нет в git-репозитории
      # vim, поэтому берём с официального зеркала (его же использует сам vim).
      local spell_dir="$HOME/.local/share/nvim/site/spell" lang url
      if mkdir -p "$spell_dir"; then
        for lang in en ru; do
          url="https://ftp.nluug.nl/pub/vim/runtime/spell/${lang}.utf-8.spl"
          if [ -s "$spell_dir/$lang.utf-8.spl" ]; then
            echo "Словарь орфографии '$lang' уже установлен — пропускаем."
          elif retry 3 curl -fsSL -o "$spell_dir/$lang.utf-8.spl" "$url"; then
            echo "Скачан словарь орфографии: $lang.utf-8.spl"
          else
            warn "Не удалось скачать словарь орфографии '$lang' (nvim предложит скачать его сам при первом использовании)."
            rm -f "$spell_dir/$lang.utf-8.spl"
          fi
        done
      else
        warn "Не удалось создать каталог словарей $spell_dir."
      fi

      # WSL: win32yank.exe для системного буфера обмена Windows
      if grep -qi microsoft /proc/version 2>/dev/null; then
        local w32="$HOME/.local/bin/win32yank.exe"
        local w32_tmp
        if [ -x "$w32" ]; then
          echo "win32yank.exe уже установлен — пропускаем."
        elif ! command -v unzip > /dev/null 2>&1; then
          warn "unzip не найден — win32yank.exe не установлен, буфер обмена WSL работать не будет."
        else
          w32_tmp="$(mktemp -d)"
          if retry 3 curl -fsSL -o "$w32_tmp/w32.zip" \
                "https://github.com/equalsraf/win32yank/releases/download/v0.1.1/win32yank-x64.zip" \
             && unzip -oq "$w32_tmp/w32.zip" -d "$w32_tmp" \
             && [ -f "$w32_tmp/win32yank.exe" ] \
             && mkdir -p "$HOME/.local/bin" \
             && cp "$w32_tmp/win32yank.exe" "$w32" \
             && chmod +x "$w32"
          then
            echo "win32yank.exe установлен в ~/.local/bin (буфер обмена WSL)."
          else
            warn "Не удалось установить win32yank.exe — буфер обмена WSL в nvim работать не будет."
          fi
          rm -rf "$w32_tmp"
        fi
      fi
    }

    # 11.6 Шаблон AstroNvim.
    if [ -d "$HOME/.config/nvim" ]; then
      if agree_no "Найден существующий ~/.config/nvim. Заменить его на чистый шаблон AstroNvim?"; then
        if backup_dir_if_exists "$HOME/.config/nvim" \
           && backup_dir_if_exists "$HOME/.local/share/nvim" \
           && backup_dir_if_exists "$HOME/.local/state/nvim" \
           && backup_dir_if_exists "$HOME/.cache/nvim"
        then
          if retry 3 git clone --depth=1 https://github.com/AstroNvim/template "$HOME/.config/nvim"; then
            rm -rf "$HOME/.config/nvim/.git"
            echo "Шаблон AstroNvim склонирован в ~/.config/nvim (плагины доустановятся при первом запуске nvim)."
            deploy_nvim_extras
          else
            warn "Не удалось клонировать шаблон AstroNvim — IDE-конфигурация не развёрнута (nvim при этом установлен)."
          fi
        fi
      else
        echo "$HOME/.config/nvim оставляем как есть."
        echo "Дополнения скрипта (буфер обмена, орфография, русская раскладка) не применялись — см. раздел «Neovim» в README проекта."
      fi
    elif retry 3 git clone --depth=1 https://github.com/AstroNvim/template "$HOME/.config/nvim"; then
      rm -rf "$HOME/.config/nvim/.git"
      echo "Шаблон AstroNvim склонирован в ~/.config/nvim (плагины доустановятся при первом запуске nvim)."
      deploy_nvim_extras
    else
      warn "Не удалось клонировать шаблон AstroNvim — IDE-конфигурация не развёрнута (nvim при этом установлен)."
    fi
  fi
fi

# Строка PATH для nvim нужна независимо от ответа на вопрос выше,
# если рабочий nvim уже лежит в /opt (например, с прошлого запуска скрипта).
# shellcheck disable=SC2016
if [ "$NVIM_OK" = "1" ] || [ -x /opt/nvim-linux-x86_64/bin/nvim ]; then
  if ! grep -qF 'export PATH="$PATH:/opt/nvim-linux-x86_64/bin"' "$ZSHRC"; then
    cat << 'EOF' >> "$ZSHRC"

# Редактор Neovim (установлен в /opt)
export PATH="$PATH:/opt/nvim-linux-x86_64/bin"
EOF
    echo "Добавлена строка PATH (/opt/nvim-linux-x86_64/bin) в $HOME/.zshrc."
  fi
fi

# Баннер-гайд и права на созданное — в самом конце, после того как
# ~/.zshrc окончательно сформирован (шаги 10/11).
ensure_banner
fix_owner

echo "=== 12. herdr и opencode ==="
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [ -x "$SCRIPT_DIR/install_opencode.sh" ]; then
  echo "herdr — рантайм для coding-агентов (держит терминалы открытыми даже при закрытии крышки)."
  echo "opencode — интерактивный CLI для разработки с AI."
  bash "$SCRIPT_DIR/install_opencode.sh" || warn "install_opencode.sh завершился с ошибкой."
else
  warn "install_opencode.sh не найден рядом с install_zsh.sh — herdr/opencode не установлены."
fi

# ------------------- Итоговый отчёт -------------------

echo ""
echo "================================================================="
echo " Установка завершена! Состояние системы:"
echo "   - Zsh + Oh My Zsh (обязательно)"
if [ "$P10K_OK" = "1" ] && [ "$THEME_WANT" = "1" ]; then
  echo "   - Тема Powerlevel10k"
fi
if [ -n "$PLUGIN_LINES" ]; then
  echo "   - Плагины zsh: автодополнение, подсветка синтаксиса"
fi
if [ -x "$HOME/.local/bin/yazi" ]; then
  echo "   - Yazi: ~/.local/bin (команда y)"
fi
if [ -x /opt/nvim-linux-x86_64/bin/nvim ]; then
  echo "   - Neovim: /opt/nvim-linux-x86_64 (команда nvim, IDE на AstroNvim)"
fi
if [ "$NVIM_EXTRAS_OK" = "1" ]; then
  echo "   - Дополнения nvim: буфер обмена (WSL/SSH/локально),"
  echo "     орфография en+ru (переключение: пробел u s),"
  echo "     хоткеи на русской раскладке (langmapper)"
fi
echo ""
echo " Дальнейшие шаги:"
echo "   1. Перезапустите терминал или выполните: zsh"
echo "   2. Настройте вид темы: p10k configure"
echo "================================================================="

# Обязательный список ошибок в самом конце
print_error_report
exit 0
