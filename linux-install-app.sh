#!/usr/bin/env bash
# Установка программ на Ubuntu / Kubuntu (24.04+)
# Запуск: bash linux-install-app.sh   (НЕ через sudo — пароль спросит сам)
# Повторный запуск безопасен: уже установленные программы пропускаются.

set -uo pipefail

if [[ $EUID -eq 0 ]]; then
  echo "Запусти скрипт от обычного пользователя, без sudo."
  exit 1
fi

FAILED=()
TMP=$(mktemp -d)
chmod 755 "$TMP"
SUDO_PID=""
trap '[[ -n "$SUDO_PID" ]] && kill "$SUDO_PID" 2>/dev/null || true; rm -rf "$TMP"' EXIT

UBUNTU_VER=""
if [[ -r /etc/os-release ]]; then
  UBUNTU_VER=$(. /etc/os-release && printf '%s' "${VERSION_ID:-}")
fi

# Версии Ubuntu для поиска пакетов: сначала текущая, затем резервные (не новее текущей)
ubuntu_versions() {
  local v seen=" "
  for v in "$UBUNTU_VER" "$@"; do
    [[ -n "$v" && "$seen" != *" $v "* ]] || continue
    if [[ "$UBUNTU_VER" =~ ^[0-9]{2}\.[0-9]{2}$ && "$v" > "$UBUNTU_VER" ]]; then continue; fi
    seen+="$v "
    echo "$v"
  done
}

step() { echo -e "\n\033[1;34m==> $1\033[0m"; }
ok()   { echo -e "\033[1;32m✔ $1\033[0m"; }
skip() { echo -e "\033[1;33m↷ $1 — уже установлен, пропускаю\033[0m"; }
fail() { echo -e "\033[1;31m✘ $1\033[0m"; FAILED+=("$1"); }
has()  { command -v "$1" >/dev/null 2>&1; }

# Установлен ли deb-пакет (имя — регулярка, без учёта регистра)
deb_installed() {
  dpkg-query -W -f='${Package} ${Status}\n' 2>/dev/null \
    | grep -iE "^(${1}) .*install ok installed" >/dev/null
}

flatpak_installed() { flatpak info "$1" >/dev/null 2>&1; }

# Ссылка на файл из GitHub-релиза: $1 = владелец/репозиторий, $2 = регулярка имени файла
gh_asset() {
  local url
  url=$(curl -fsSL "https://api.github.com/repos/$1/releases/latest" 2>/dev/null \
    | grep -oE '"browser_download_url": *"[^"]+"' | cut -d'"' -f4 | grep -iE "$2" | head -1)
  if [[ -z "$url" ]]; then
    url=$(curl -fsSL "https://api.github.com/repos/$1/releases?per_page=30" 2>/dev/null \
      | grep -oE '"browser_download_url": *"[^"]+"' | cut -d'"' -f4 | grep -iE "$2" | head -1)
  fi
  echo "$url"
}

install_deb() { # $1 = название, $2 = URL
  if [[ -z "$2" ]]; then fail "$1 (не найдена ссылка на скачивание)"; return; fi
  if wget -q --show-progress -O "$TMP/pkg.deb" "$2" && sudo apt install -y "$TMP/pkg.deb"; then
    ok "$1"
  else
    fail "$1"
  fi
}

install_flatpak() { # $1 = название, $2 = ID
  if flatpak_installed "$2"; then skip "$1"; return; fi
  if sudo flatpak install -y --noninteractive flathub "$2"; then ok "$1"; else fail "$1"; fi
}

# Запрашиваем пароль один раз и держим sudo активным
sudo -v
while true; do sudo -n true; sleep 60; kill -0 "$$" || exit; done 2>/dev/null &
SUDO_PID=$!

# ---------- Подготовка ----------
step "Обновление системы и базовые пакеты"
sudo apt update && sudo apt upgrade -y
BASE_PKGS=(curl wget gnupg flatpak)
if deb_installed "plasma-discover"; then
  BASE_PKGS+=(plasma-discover-backend-flatpak)
elif deb_installed "gnome-software"; then
  BASE_PKGS+=(gnome-software-plugin-flatpak)
fi
sudo apt install -y "${BASE_PKGS[@]}"
sudo flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo

# ---------- Криптография и пароли ----------
step "VeraCrypt"
if deb_installed "veracrypt"; then skip "VeraCrypt"; else
  VC_OK=0
  while IFS= read -r V; do
    VC_URL="https://launchpad.net/veracrypt/trunk/1.26.24/+download/veracrypt-1.26.24-Ubuntu-${V}-amd64.deb"
    if wget -q --spider "$VC_URL"; then
      install_deb "VeraCrypt (сборка $V)" "$VC_URL"
      VC_OK=1
      break
    fi
  done < <(ubuntu_versions 26.04 25.04 24.04)
  [[ $VC_OK -eq 1 ]] || fail "VeraCrypt (не найдена сборка для Ubuntu ${UBUNTU_VER:-unknown})"
fi

step "Cryptomator (PPA / Flathub)"
if deb_installed "cryptomator" || flatpak_installed "org.cryptomator.Cryptomator"; then
  skip "Cryptomator"
else
  sudo apt install -y software-properties-common
  if sudo add-apt-repository -y ppa:sebastian-stenzel/cryptomator \
     && sudo apt update \
     && sudo apt install -y cryptomator; then
    ok "Cryptomator (PPA)"
  else
    echo "PPA Cryptomator недоступен для этой версии Ubuntu — откатываю PPA и ставлю из Flathub..."
    sudo add-apt-repository -y --remove ppa:sebastian-stenzel/cryptomator >/dev/null 2>&1 || true
    install_flatpak "Cryptomator (Flathub)" org.cryptomator.Cryptomator
  fi
fi

step "Bitwarden"
install_flatpak "Bitwarden" com.bitwarden.desktop

# ---------- Браузеры ----------
step "Google Chrome"
if deb_installed "google-chrome-stable"; then skip "Google Chrome"; else
  install_deb "Google Chrome" \
    "https://dl.google.com/linux/direct/google-chrome-stable_current_amd64.deb"
fi

step "Brave"
if deb_installed "brave-browser"; then skip "Brave"; else
  if curl -fsS https://dl.brave.com/install.sh | sh; then ok "Brave"; else fail "Brave"; fi
fi

step "Firefox"
if has firefox; then skip "Firefox"; else
  if sudo snap install firefox; then ok "Firefox"; else fail "Firefox"; fi
fi

# ---------- Разработка ----------
step "Zed"
if has zed || [[ -x "$HOME/.local/bin/zed" ]]; then skip "Zed"; else
  if curl -fsSL https://zed.dev/install.sh | sh; then ok "Zed"; else fail "Zed"; fi
fi

step "OpenCode"
if has opencode || [[ -x "$HOME/.local/bin/opencode" ]] || [[ -x "$HOME/.opencode/bin/opencode" ]]; then
  skip "OpenCode"
else
  if curl -fsSL https://opencode.ai/install | bash; then
    ok "OpenCode"
  else
    fail "OpenCode"
  fi
fi

step "OpenAI Codex"
if has codex || [[ -x "$HOME/.local/bin/codex" ]]; then
  skip "OpenAI Codex"
else
  if curl -fsSL https://chatgpt.com/codex/install.sh | sh; then
    ok "OpenAI Codex"
  else
    fail "OpenAI Codex"
  fi
fi

# ---------- Виртуализация ----------
step "Virtual Machine Manager (QEMU/KVM + libvirt)"
if deb_installed "virt-manager"; then skip "Virtual Machine Manager"; else
  if ! grep -Eq '(vmx|svm)' /proc/cpuinfo; then
    echo "Внимание: аппаратная виртуализация (VT-x/AMD-V) не видна — включи её в BIOS/UEFI."
  fi
  if sudo apt install -y virt-manager qemu-system-x86 libvirt-daemon-system libvirt-clients \
       bridge-utils ovmf swtpm-tools; then
    sudo systemctl enable --now libvirtd
    sudo usermod -aG libvirt,kvm "$USER"
    # Стандартная NAT-сеть для виртуалок: автозапуск
    sudo virsh net-autostart default >/dev/null 2>&1
    sudo virsh net-start default >/dev/null 2>&1
    ok "Virtual Machine Manager (группы libvirt/kvm применятся после перезагрузки)"
  else
    fail "Virtual Machine Manager"
  fi
fi

# ---------- Утилиты ----------
step "PeaZip (Flathub)"
install_flatpak "PeaZip" io.github.peazip.PeaZip

# ---------- Офис ----------
step "ONLYOFFICE Desktop Editors (snap)"
if snap list onlyoffice-desktopeditors >/dev/null 2>&1; then skip "ONLYOFFICE"; else
  if sudo snap install onlyoffice-desktopeditors; then ok "ONLYOFFICE"; else fail "ONLYOFFICE"; fi
fi

# ---------- Мессенджеры и медиа ----------
step "Telegram"
install_flatpak "Telegram" org.telegram.desktop

step "VLC (snap)"
if snap list vlc >/dev/null 2>&1; then skip "VLC"; else
  if sudo snap install vlc; then ok "VLC"; else fail "VLC"; fi
fi

# ---------- SSH-клиенты ----------
step "Voltius (apt-репозиторий)"
if deb_installed "voltius"; then skip "Voltius"; else
  if sudo install -d -m 755 /usr/share/keyrings \
     && curl -fsSL https://repo.voltius.app/voltius.gpg \
       | sudo gpg --dearmor --yes -o /usr/share/keyrings/voltius.gpg \
     && echo "deb [signed-by=/usr/share/keyrings/voltius.gpg] https://repo.voltius.app/deb stable main" \
       | sudo tee /etc/apt/sources.list.d/voltius.list >/dev/null \
     && sudo apt update \
     && sudo apt install -y voltius; then
    ok "Voltius"
  else
    fail "Voltius"
  fi
fi

# ---------- VPN-клиенты ----------
step "Happ (happ.su)"
if deb_installed "happ(-desktop)?"; then skip "Happ"; else
  install_deb "Happ" "$(gh_asset Happ-proxy/happ-desktop '(linux[._-]x64|amd64)\.deb$')"
fi

step "INCY (incy.cc)"
if deb_installed "incy(-desktop|-client)?"; then skip "INCY"; else
  install_deb "INCY" "$(gh_asset INCY-DEV/incy-platforms 'incy-linux-x64\.deb$')"
fi

step "AmneziaVPN (клиент AmneziaWG)"
if [[ -d /opt/AmneziaVPN ]] || has AmneziaVPN; then skip "AmneziaVPN"; else
  sudo apt install -y libxcb-cursor0 libxcb-xinerama0
  AMN_URL=$(gh_asset amnezia-vpn/amnezia-client 'linux_x64\.tar$')
  if [[ -n "$AMN_URL" ]] && wget -q --show-progress -O "$TMP/amnezia.tar" "$AMN_URL" \
     && tar -xf "$TMP/amnezia.tar" -C "$TMP"; then
    AMN_BIN=$(find "$TMP" -maxdepth 2 -name '*.bin' | head -1)
    if [[ -n "$AMN_BIN" ]]; then
      chmod +x "$AMN_BIN"
      echo "Откроется графический установщик AmneziaVPN — пройди его кнопкой «Далее»."
      if "$AMN_BIN"; then ok "AmneziaVPN"; else fail "AmneziaVPN"; fi
    else
      fail "AmneziaVPN (в архиве нет установщика)"
    fi
  else
    fail "AmneziaVPN (не удалось скачать)"
  fi
fi

# ---------- MEGA ----------
step "MEGAsync + расширение файлового менеджера"
if deb_installed "megasync"; then skip "MEGAsync"; else
  MEGA_OK=0
  while IFS= read -r V; do
    BASE="https://mega.nz/linux/repo/xUbuntu_${V}/amd64"
    if wget -q --spider "$BASE/megasync-xUbuntu_${V}_amd64.deb"; then
      install_deb "MEGAsync (сборка $V)" "$BASE/megasync-xUbuntu_${V}_amd64.deb"
      if has dolphin && wget -q --spider "$BASE/dolphin-megasync-xUbuntu_${V}_amd64.deb"; then
        install_deb "Dolphin-MEGAsync" "$BASE/dolphin-megasync-xUbuntu_${V}_amd64.deb"
      fi
      if has nautilus && wget -q --spider "$BASE/nautilus-megasync-xUbuntu_${V}_amd64.deb"; then
        install_deb "Nautilus-MEGAsync" "$BASE/nautilus-megasync-xUbuntu_${V}_amd64.deb"
      fi
      MEGA_OK=1
      break
    fi
  done < <(ubuntu_versions 26.04 25.10 24.04)
  [[ $MEGA_OK -eq 1 ]] || fail "MEGAsync (нет сборки для Ubuntu ${UBUNTU_VER:-unknown})"
fi

# ---------- Итог ----------
echo
if [[ ${#FAILED[@]} -eq 0 ]]; then
  echo -e "\033[1;32mВсё установлено.\033[0m"
else
  echo -e "\033[1;31mНе удалось установить:\033[0m"
  printf '  - %s\n' "${FAILED[@]}"
fi
echo "Перезагрузись, чтобы Flatpak-приложения, ~/.local/bin (zed) и ~/.opencode/bin (opencode) появились в меню и PATH,"
echo "а членство в группах libvirt/kvm вступило в силу (иначе virt-manager будет просить пароль)."
