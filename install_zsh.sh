#!/bin/bash

# =================================================================
#  The-Best-Terminal — настройка терминала Zsh + Oh My Zsh + p10k
#  Опционально (интерактивные вопросы): nano, yazi.
#  Работает и от root, и от обычного пользователя.
#  Критические ошибки прерывают установку, некритичные собираются
#  и выводятся списком в конце работы скрипта.
# =================================================================

set -e

# Режим без вопросов (CI/тесты): все вопросы принимают ответ по умолчанию (Да)
NONINTERACTIVE="${NONINTERACTIVE:-0}"

# ------------------- Обработка ошибок -------------------

ERRORS=()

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
    echo " Установка в целом завершена, но перечисленное могло не настроиться."
  fi
  echo "======================================================="
}

die() {
  echo "" >&2
  echo "[X] КРИТИЧЕСКАЯ ОШИБКА: установка прервана." >&2
  echo "    Причина: $*" >&2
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

# ------------------- Интерактивность -------------------
# Частый случай поломки: запуск через "curl ... | bash" — stdin занят самим
# скриптом, и read будет читать его текст. Пробуем переподключиться к терминалу.

if [ "$NONINTERACTIVE" != "1" ] && [ ! -t 0 ]; then
  if ! exec 0< /dev/tty 2> /dev/null; then
    echo "[X] Не найден интерактивный терминал (запуск через пайп?)." >&2
    echo "    Скачайте скрипт и запустите файлом:" >&2
    echo "      bash install_zsh.sh" >&2
    exit 1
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

echo "=== 1. Обновление пакетов и установка Zsh, Git, Curl, Unzip ==="
$SUDO apt update || die "'apt update' завершился с ошибкой — проверьте сеть и репозитории."
if ! $SUDO apt install -y zsh git curl unzip; then
  die "Не удалось установить базовые пакеты (zsh/git/curl/unzip) — продолжение невозможно."
fi
command -v zsh > /dev/null || die "zsh не появился в системе после установки."

echo "=== 2. Резервная копия текущего ~/.zshrc ==="
if [ -f "$HOME/.zshrc" ]; then
  TS="$(date +%Y%m%d-%H%M%S)"
  cp "$HOME/.zshrc" "$HOME/.zshrc.bak.$TS" || warn "Не удалось создать бэкап ~/.zshrc — файл будет перезаписан без копии."
else
  echo "$HOME/.zshrc не найден — копия не требуется."
fi

echo "=== 3. Очистка старых конфигураций Oh My Zsh ==="
rm -rf "$HOME/.oh-my-zsh"
rm -f "$HOME/.zshrc"

echo "=== 4. Установка Oh My Zsh (тихий режим) ==="
# Важно: в окружении zsh уже может быть экспортирована переменная ZSH,
# указывающая на чужую папку — принудительно задаём целевую директорию.
export ZSH="$HOME/.oh-my-zsh"
OMZ_OK=0
for OMZ_ATTEMPT in 1 2; do
  OMZ_INSTALLER="$(curl -fsSL --retry 2 https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" \
    || { echo "  Не удалось скачать установщик Oh My Zsh (попытка $OMZ_ATTEMPT/2)." >&2; continue; }
  if RUNZSH=no KEEP_ZSHRC=no sh -c "$OMZ_INSTALLER" "" --unattended && [ -d "$HOME/.oh-my-zsh" ]; then
    OMZ_OK=1
    break
  fi
  echo "  Установка Oh My Zsh не удалась (попытка $OMZ_ATTEMPT/2), пробую ещё раз..." >&2
done
if [ "$OMZ_OK" -ne 1 ]; then
  die "Oh My Zsh так и не установился после 2 попыток. Без него настройка Zsh невозможна."
fi

ZSH_CUSTOM="$HOME/.oh-my-zsh/custom"

echo "=== 5. Скачивание темы Powerlevel10k ==="
P10K_OK=0
if retry 3 git clone --depth=1 https://github.com/romkatv/powerlevel10k.git "$ZSH_CUSTOM/themes/powerlevel10k"; then
  P10K_OK=1
else
  warn "Тема Powerlevel10k не скачалась — zsh будет использовать стандартную тему omz."
fi

echo "=== 6. Скачивание плагинов автодополнения и подсветки ==="
PLUGIN_LINES=""
install_plugin() {
  # $1 — имя плагина, $2 — URL. Успешно скачанный плагин попадёт в .zshrc.
  if retry 3 git clone --depth=1 "$2" "$ZSH_CUSTOM/plugins/$1"; then
    PLUGIN_LINES+="    $1"$'\n'
  else
    warn "Плагин '$1' не скачался — он не будет добавлен в .zshrc."
  fi
}
install_plugin zsh-autosuggestions https://github.com/zsh-users/zsh-autosuggestions
install_plugin zsh-syntax-highlighting https://github.com/zsh-users/zsh-syntax-highlighting.git

echo "=== 7. Генерация правильного файла .zshrc ==="
ZSHRC="$HOME/.zshrc"
# Кавычки вокруг 'EOF' важны: Bash не должен трогать переменные внутри!
cat << 'EOF' > "$ZSHRC"
# Включение Powerlevel10k Instant Prompt. Должно быть в самом верху файла.
if [[ -r "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh" ]]; then
  source "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh"
fi

# Путь к установке Oh My Zsh.
export ZSH="$HOME/.oh-my-zsh"

EOF

if [ "$P10K_OK" = "1" ]; then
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

echo "=== 8. Смена командной оболочки по умолчанию на Zsh ==="
ZSH_PATH="$(command -v zsh)"
set +e
chsh -s "$ZSH_PATH"
CHSH_STATUS=$?
set -e
if [ "$CHSH_STATUS" -ne 0 ]; then
  warn "Не удалось сменить оболочку через chsh (код $CHSH_STATUS). Выполните вручную: chsh -s $ZSH_PATH или войдите командой 'zsh'."
fi

echo "=== 9. Предупреждение о шрифтах в приветствии (MOTD) ==="
$SUDO tee /etc/motd > /dev/null << 'EOF' || warn "Не удалось записать /etc/motd (нет прав?)."

=================================================================
 ВНИМАНИЕ: Если у вас не установлен шрифт, то некоторые
 иконки в терминале Zsh могут отображаться неправильно!
 Скачайте и установите шрифт MesloLGS NF по этой ссылке:
 https://github.com/romkatv/powerlevel10k/blob/master/font.md
=================================================================

=================================================================
 ГАЙД ПО КОМАНДАМ:
    zsh - войти в новый красивый терминал.
    p10k configure - конфигурация визуального отображения темы.
    y (yazi) - файловый менеджер (если установлен).
=================================================================

EOF

echo "=== 10. Настройка редактора Nano (~/.nanorc) ==="
if agree "Улучшить конфигурацию nano (~/.nanorc)?"; then
  cat << 'EOF' > "$HOME/.nanorc" || warn "Не удалось записать ~/.nanorc."
set linenumbers
# set mouse
set softwrap
set autoindent
set tabsize 4
set tabstospaces
include "/usr/share/nano/*.nanorc"
EOF
else
  echo "Пропускаем настройку nano."
fi

echo "=== 11. Установка файлового менеджера Yazi ==="
YAZI_OK=0
ARCH="$(uname -m)"
if [ "$ARCH" != "x86_64" ]; then
  warn "Yazi пропущен: архитектура $ARCH не поддерживается автоматической установкой (нужен x86_64)."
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

if [ "$YAZI_OK" = "1" ]; then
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
fi

# ------------------- Итоговый отчёт -------------------

echo ""
echo "================================================================="
echo " Установка завершена! Установлено:"
echo "   - Zsh + Oh My Zsh (обязательно)"
if [ "$P10K_OK" = "1" ]; then
  echo "   - Тема Powerlevel10k"
fi
if [ -n "$PLUGIN_LINES" ]; then
  echo "   - Плагины zsh: автодополнение, подсветка синтаксиса"
fi
echo "   - Конфигурация ~/.zshrc (+ PATH ~/.local/bin)"
echo ""
echo " Дальнейшие шаги:"
echo "   1. Перезапустите терминал или выполните: zsh"
echo "   2. Настройте вид темы: p10k configure"
if [ "$YAZI_OK" = "1" ]; then
  echo "   3. Файловый менеджер: команда y"
fi
echo "================================================================="

# Обязательный список ошибок в самом конце
print_error_report
exit 0
