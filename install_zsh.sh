#!/bin/bash

# =================================================================
#  The-Best-Terminal — настройка терминала Zsh + Oh My Zsh (+ p10k)
#  Опционально (интерактивные вопросы): nano, yazi.
#
#  Скрипт ИДЕМПОТЕНТЕН: его можно безопасно запускать повторно
#  на системе, где уже работала предыдущая версия.
#    - существующие Oh My Zsh/zsh не переустанавливаются;
#    - перезапись ~/.zshrc — только с явного согласия (Enter = Нет);
#    - строки в .zshrc/.nanorc/MOTD не дублируются;
#    - плагины/тема не перекачиваются, если каталоги уже есть.
#
#  Работает и от root, и от обычного пользователя.
#  Критические ошибки прерывают установку, некритичные собираются
#  и выводятся списком в конце работы скрипта.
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
CUR_SHELL="$(getent passwd "$(id -u)" 2>/dev/null | cut -d: -f7)"
if [ -z "$CUR_SHELL" ]; then
  CUR_SHELL="$(grep "^$(id -un):" /etc/passwd | cut -d: -f7)"
fi
if [ "$CUR_SHELL" = "$ZSH_PATH" ]; then
  echo "Оболочка по умолчанию уже zsh — пропускаем."
else
  set +e
  chsh -s "$ZSH_PATH"
  CHSH_STATUS=$?
  set -e
  if [ "$CHSH_STATUS" -ne 0 ]; then
    warn "Не удалось сменить оболочку через chsh (код $CHSH_STATUS). Выполните вручную: chsh -s $ZSH_PATH или войдите командой 'zsh'."
  fi
fi

echo "=== 7. Предупреждение о шрифтах в приветствии (MOTD) ==="
# Актуальным считаем MOTD, где есть и предупреждение о шрифтах, и строка про nvim:
# при выходе новых шагов установки старые записи корректно обновятся один раз.
if grep -q "MesloLGS NF" /etc/motd 2>/dev/null && grep -q "открыть редактор Neovim" /etc/motd 2>/dev/null; then
  echo "MOTD уже содержит предупреждение о шрифтах и строку nvim — пропускаем."
else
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
    nvim - открыть редактор Neovim (IDE).
    y (yazi) - файловый менеджер (если установлен).
=================================================================

EOF
fi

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
# Включение Powerlevel10k Instant Prompt. Должно быть в самом верху файла.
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
  # 11.1 Рекомендуемые зависимости: поиск в telescope, компиляция парсеров treesitter.
  if ! $SUDO apt install -y ripgrep build-essential; then
    warn "Не удалось установить зависимости Neovim (ripgrep/build-essential) — редактор установится, но часть функций может не работать."
  fi

  # 11.2 Старый nvim из apt мог остаться от предыдущих попыток — убираем тихо:
  # пакеты могли никогда и не быть установлены, статус не важен.
  set +e
  $SUDO apt remove -y nvim neovim > /dev/null 2>&1
  set -e

  # 11.3 Свежий релиз Neovim с GitHub в /opt. Повторный запуск обновляет
  # существующую установку поверх.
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

    # 11.5 Шаблон AstroNvim.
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
          else
            warn "Не удалось клонировать шаблон AstroNvim — IDE-конфигурация не развёрнута (nvim при этом установлен)."
          fi
        fi
      else
        echo "$HOME/.config/nvim оставляем как есть."
      fi
    elif retry 3 git clone --depth=1 https://github.com/AstroNvim/template "$HOME/.config/nvim"; then
      rm -rf "$HOME/.config/nvim/.git"
      echo "Шаблон AstroNvim склонирован в ~/.config/nvim (плагины доустановятся при первом запуске nvim)."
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
echo ""
echo " Дальнейшие шаги:"
echo "   1. Перезапустите терминал или выполните: zsh"
echo "   2. Настройте вид темы: p10k configure"
echo "================================================================="

# Обязательный список ошибок в самом конце
print_error_report
exit 0
