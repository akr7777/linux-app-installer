#!/usr/bin/env bash
# Обновление установленных программ на Ubuntu / Kubuntu (24.04+)
# Запуск: bash linux-update-app.sh   (НЕ через sudo — пароль спросит сам)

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

step() { echo -e "\n\033[1;34m==> $1\033[0m"; }
ok()   { echo -e "\033[1;32m✔ $1\033[0m"; }
skip() { echo -e "\033[1;33m↷ $1\033[0m"; }
fail() { echo -e "\033[1;31m✘ $1\033[0m"; FAILED+=("$1"); }
has()  { command -v "$1" >/dev/null 2>&1; }

# Имя установленного deb-пакета по регулярке (без учёта регистра)
deb_pkg_name() {
  dpkg-query -W -f='${Package} ${Status}\n' 2>/dev/null \
    | awk -v re="^(${1})$" 'BEGIN{IGNORECASE=1} $0 ~ /install ok installed$/ && $1 ~ re {print $1; exit}'
}

deb_version() {
  dpkg-query -W -f='${Version}\n' "$1" 2>/dev/null | head -1
}

# Получение tag_name и URL ассета из GitHub-релиза:
# Выводит две строки: 1) tag_name (без ведущей v), 2) browser_download_url
gh_latest_asset() {
  local repo="$1" pattern="$2" json url tag
  for endpoint in "releases/latest" "releases?per_page=30"; do
    json=$(curl -fsSL "https://api.github.com/repos/$repo/$endpoint" 2>/dev/null) || continue
    url=$(printf '%s\n' "$json" \
      | grep -oE '"browser_download_url": *"[^"]+"' \
      | cut -d'"' -f4 \
      | grep -iE "$pattern" \
      | head -1)
    if [[ -n "$url" ]]; then
      tag=$(printf '%s\n' "$url" | sed -nE 's#.*/releases/download/([^/]+)/.*#\1#p')
      tag="${tag#v}"
      printf '%s\n%s\n' "$tag" "$url"
      return 0
    fi
  done
  return 1
}

install_deb() { # $1 = название, $2 = URL
  if [[ -z "$2" ]]; then fail "$1 (не найдена ссылка на скачивание)"; return 1; fi
  if wget -q --show-progress -O "$TMP/pkg.deb" "$2" && sudo apt install -y "$TMP/pkg.deb"; then
    ok "$1"
    return 0
  else
    fail "$1"
    return 1
  fi
}

update_gh_deb() { # $1 = название, $2 = регулярка имени deb-пакета, $3 = repo, $4 = регулярка файла
  local name="$1" pkg_re="$2" repo="$3" file_re="$4"
  local pkg installed_ver info latest_ver url

  pkg=$(deb_pkg_name "$pkg_re")
  if [[ -z "$pkg" ]]; then
    skip "$name — не установлен, пропускаю"
    return
  fi

  installed_ver=$(deb_version "$pkg")
  info=$(gh_latest_asset "$repo" "$file_re") || {
    fail "$name (не удалось проверить релиз на GitHub)"
    return
  }

  latest_ver=$(printf '%s\n' "$info" | sed -n '1p')
  url=$(printf '%s\n' "$info" | sed -n '2p')

  if [[ -n "$latest_ver" && -n "$installed_ver" ]] \
     && ! dpkg --compare-versions "$latest_ver" gt "$installed_ver"; then
    ok "$name — уже актуальная версия ($installed_ver)"
    return
  fi

  echo "Найдена новая версия $name: ${latest_ver:-неизвестно} (установлена: ${installed_ver:-неизвестно})"
  install_deb "$name" "$url"
}

# Запрашиваем пароль один раз и держим sudo активным
sudo -v
while true; do sudo -n true; sleep 60; kill -0 "$$" || exit; done 2>/dev/null &
SUDO_PID=$!

# ---------- APT (система, Chrome, Brave, Cryptomator PPA, Voltius, MEGAsync, virt-manager) ----------
step "Обновление APT-пакетов"
if sudo apt update && sudo apt upgrade -y; then
  ok "APT-пакеты обновлены"
else
  fail "APT-пакеты"
fi

# ---------- Flatpak (Bitwarden, Cryptomator, PeaZip, Telegram) ----------
step "Обновление Flatpak-приложений"
if has flatpak; then
  if sudo flatpak update -y --noninteractive; then
    ok "Flatpak-приложения обновлены"
  else
    fail "Flatpak-приложения"
  fi
else
  skip "Flatpak не установлен — пропускаю"
fi

# ---------- Snap (Firefox, ONLYOFFICE, VLC) ----------
step "Обновление Snap-пакетов"
if has snap; then
  if sudo snap refresh; then
    ok "Snap-пакеты обновлены"
  else
    fail "Snap-пакеты"
  fi
else
  skip "Snap не установлен — пропускаю"
fi

# ---------- Разработка ----------
step "Zed"
if has zed || [[ -x "$HOME/.local/bin/zed" ]]; then
  if curl -fsSL https://zed.dev/install.sh | sh; then
    ok "Zed"
  else
    fail "Zed"
  fi
else
  skip "Zed — не установлен, пропускаю"
fi

step "OpenCode"
if has opencode || [[ -x "$HOME/.local/bin/opencode" ]] || [[ -x "$HOME/.opencode/bin/opencode" ]]; then
  if curl -fsSL https://opencode.ai/install | bash; then
    ok "OpenCode"
  else
    fail "OpenCode"
  fi
else
  skip "OpenCode — не установлен, пропускаю"
fi

step "OpenAI Codex"
if has codex || [[ -x "$HOME/.local/bin/codex" ]]; then
  if curl -fsSL https://chatgpt.com/codex/install.sh | sh; then
    ok "OpenAI Codex"
  else
    fail "OpenAI Codex"
  fi
else
  skip "OpenAI Codex — не установлен, пропускаю"
fi

# ---------- VPN-клиенты из GitHub ----------
step "Happ (GitHub)"
update_gh_deb "Happ" "happ(-desktop)?" "Happ-proxy/happ-desktop" '(linux[._-]x64|amd64)\.deb$'

step "INCY (GitHub)"
update_gh_deb "INCY" "incy(-desktop|-client)?" "INCY-DEV/incy-platforms" 'incy-linux-x64\.deb$'

step "AmneziaVPN (GitHub)"
if [[ -d /opt/AmneziaVPN ]] || has AmneziaVPN; then
  AMN_INFO=$(gh_latest_asset "amnezia-vpn/amnezia-client" 'linux_x64\.tar$' || true)
  AMN_TAG=$(printf '%s\n' "$AMN_INFO" | sed -n '1p')
  AMN_URL=$(printf '%s\n' "$AMN_INFO" | sed -n '2p')
  if [[ -z "$AMN_URL" ]]; then
    fail "AmneziaVPN (не удалось получить ссылку с GitHub)"
  else
    read -r -p "Последний релиз AmneziaVPN на GitHub: ${AMN_TAG:-неизвестно}. Скачать и запустить установщик? [y/N] " REPLY
    if [[ "$REPLY" =~ ^[YyДд]$ ]]; then
      if wget -q --show-progress -O "$TMP/amnezia.tar" "$AMN_URL" \
         && tar -xf "$TMP/amnezia.tar" -C "$TMP"; then
        AMN_BIN=$(find "$TMP" -maxdepth 2 -name '*.bin' | head -1)
        if [[ -n "$AMN_BIN" ]]; then
          chmod +x "$AMN_BIN"
          echo "Откроется графический установщик AmneziaVPN — пройди его шаги."
          if "$AMN_BIN"; then ok "AmneziaVPN"; else fail "AmneziaVPN"; fi
        else
          fail "AmneziaVPN (в архиве нет установщика)"
        fi
      else
        fail "AmneziaVPN (не удалось скачать)"
      fi
    else
      skip "AmneziaVPN — обновление пропущено пользователем"
    fi
  fi
else
  skip "AmneziaVPN — не установлен, пропускаю"
fi

# ---------- Итог ----------
echo
if [[ ${#FAILED[@]} -eq 0 ]]; then
  echo -e "\033[1;32mОбновление завершено без ошибок.\033[0m"
else
  echo -e "\033[1;31mНе удалось обновить:\033[0m"
  printf '  - %s\n' "${FAILED[@]}"
fi
