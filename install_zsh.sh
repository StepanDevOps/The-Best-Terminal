#!/bin/bash

# Останавливать работу при любой ошибке
set -e

echo "=== 1. Обновление пакетов и установка Zsh, Git, Curl ==="
sudo apt update
sudo apt install zsh git curl -y

echo "=== 2. Очистка старых конфигураций (если они были) ==="
rm -rf "$HOME/.oh-my-zsh"
rm -f "$HOME/.zshrc"

echo "=== 3. Установка Oh My Zsh (в тихом режиме) ==="
# Временно отключаем set -e для стороннего скрипта
set +e
RUNZSH=no KEEP_ZSHRC=no sh -c "$(curl -fsSL https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh)" "" --unattended
set -e

# Очередной раз явно задаем переменную для путей Oh My Zsh
ZSH_CUSTOM="$HOME/.oh-my-zsh/custom"

echo "=== 4. Скачивание темы Powerlevel10k ==="
git clone --depth=1 https://github.com/romkatv/powerlevel10k.git "$ZSH_CUSTOM/themes/powerlevel10k"

echo "=== 5. Скачивание плагинов автодополнения и подсветки ==="
git clone https://github.com/zsh-users/zsh-autosuggestions "$ZSH_CUSTOM/plugins/zsh-autosuggestions"
git clone https://github.com/zsh-users/zsh-syntax-highlighting.git "$ZSH_CUSTOM/plugins/zsh-syntax-highlighting"

echo "=== 6. Генерация правильного файла .zshrc ==="
# Кавычки вокруг 'EOF' критически важны, чтобы Bash не трогал переменные внутри!
cat << 'EOF' > "$HOME/.zshrc"
# Включение Powerlevel10k Instant Prompt. Должно быть в самом верху файла.
if [[ -r "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${%:-%n}.zsh" ]]; then
  source "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${%:-%n}.zsh"
fi

# Путь к вашей установке Oh My Zsh.
export ZSH="$HOME/.oh-my-zsh"

# Установка темы Powerlevel10k
ZSH_THEME="powerlevel10k/powerlevel10k"

# Список подключаемых плагинов (включая скачанные)
plugins=(
    git
    z
    zsh-autosuggestions
    zsh-syntax-highlighting
)

# Загрузка Oh My Zsh
source $ZSH/oh-my-zsh.sh

# Подключение пользовательских настроек p10k, если файл существует
[[ ! -f ~/.p10k.zsh ]] || source ~/.p10k.zsh
EOF

echo "=== 7. Смена командной оболочки по умолчанию на Zsh ==="
chsh -s "$(which zsh)"

echo "=== 8. Добавление предупреждения о шрифтах в приветствие (MOTD) ==="
sudo tee /etc/motd > /dev/null << 'EOF'

=================================================================
 ВНИМАНИЕ: Если у вас не установлен шрифт, то некоторые
 иконки в терминале Zsh могут отображаться неправильно!
 Скачайте и установите шрифт MesloLGS NF по этой ссылке:
 https://github.com/romkatv/powerlevel10k/blob/master/font.md
=================================================================

=================================================================
 ГАЙД ПО КОМАНДАМ:
    zsh - войти в новый красивый терминал.
    y (yazi) - открыть файловый менеджер.
    p10k configure - конфигурация визуального отображения темы oh my zsh.
=================================================================

EOF

echo "=== 9. Настройка редактора Nano (~/.nanorc) ==="
cat << 'EOF' > "$HOME/.nanorc"
set linenumbers
# set mouse
set softwrap
set autoindent
set tabsize 4
set tabstospaces
include "/usr/share/nano/*.nanorc"
EOF

echo "=== 10. Установка и настройка файлового менеджера Yazi ==="
sudo snap install yazi --classic

# Прямое добавление путей и функции в .zshrc
cat << 'EOF' >> "$HOME/.zshrc"

# Добавление путей для Snap-пакетов
export PATH=$PATH:/snap/bin

# Интеграция Yazi (автоматический cd при выходе)
function y() {
        local tmp cwd; tmp="$(mktemp -t "yazi-cwd.XXXXXX")"
        command yazi "$@" --cwd-file="$tmp"
        IFS= read -r -d '' cwd < "$tmp"
        [ "$cwd" != "$PWD" ] && [ -d "$cwd" ] && builtin cd -- "$cwd" || builtin true
        command rm -f -- "$tmp"
}
EOF

echo ""
echo "================================================================="
echo " Настройка завершена успешно! Все плагины установлены."
echo "================================================================="
