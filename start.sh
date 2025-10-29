#!/usr/bin/env bash
# start.sh
# Kompletny setup pod node/serwer (Ubuntu 22.04 LTS): narzędzia, Wi-Fi, SSH, UFW, Tailscale.
# - Kolorowy output
# - Log do /var/log/start-setup.log
# - Auto-eskalacja do roota (sudo re-exec)
# - Instalacja: curl, wget, git, jq, tmux, htop, net-tools, ufw, nano, network-manager (nmcli), linux-firmware, magic-wormhole, tailscale, ca-certificates
# - Włączenie UFW (tylko 22/tcp)
# - Restart NetworkManagera
# - Skan Wi-Fi + instrukcja połączenia
# - Diagnostyka: ping, IP LAN, IP publiczny, nasłuchujące porty
# - Ustawienie tymczasowego hasła roota i info jak zmienić

set -euo pipefail

############################
# Kolory i helpery
############################
RESET="$(tput sgr0 || true)"
BOLD="$(tput bold || true)"
GREEN="$(tput setaf 2 || true)"
YELLOW="$(tput setaf 3 || true)"
RED="$(tput setaf 1 || true)"
BLUE="$(tput setaf 4 || true)"
CYAN="$(tput setaf 6 || true)"

info()   { echo -e "${BLUE}ℹ${RESET} $*"; }
ok()     { echo -e "${GREEN}✅${RESET} $*"; }
warn()   { echo -e "${YELLOW}⚠${RESET}  $*"; }
err()    { echo -e "${RED}❌${RESET} $*"; }
section(){ echo -e "\n${BOLD}${CYAN}── $* ─────────────────────────────────────${RESET}"; }

############################
# Log
############################
LOGFILE="/var/log/start-setup.log"
TEMP_LOG="/tmp/start-setup.$$.log"   # log tymczasowy przed eskalacją
exec > >(tee -a "$TEMP_LOG") 2>&1

############################
# Auto-eskalacja do roota
############################
if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  warn "Skrypt nie jest uruchomiony jako root – próba ponownego uruchomienia przez sudo..."
  if command -v sudo >/dev/null 2>&1; then
    sudo bash -c "mkdir -p /var/log; touch '$LOGFILE'; chmod 600 '$LOGFILE'"
    sudo bash -c "cat '$TEMP_LOG' >> '$LOGFILE' || true"
    exec sudo -E bash "$0" "$@"
  else
    err "Brak sudo. Uruchom jako root: 'sudo $0' lub 'su -c $0'"
    exit 1
  fi
fi

# Od tego miejsca mamy roota – przełącz log na docelowy
mkdir -p /var/log
touch "$LOGFILE"
chmod 600 "$LOGFILE"
# Po re-execu TEMP_LOG ma inne $$, więc kopiowanie starego nie ma sensu – od teraz logujemy bezpośrednio do LOGFILE
exec > >(tee -a "$LOGFILE") 2>&1
rm -f "$TEMP_LOG" 2>/dev/null || true

trap 'err "Wystąpił błąd. Sprawdź log: $LOGFILE"' ERR

section "Start: przygotowanie systemu"
ok "Log instalacji: $LOGFILE"
info "Data: $(date)"
info "Host: $(hostnamectl 2>/dev/null | sed -n '1,6p' || hostname)"

############################
# Aktualizacja systemu (bez płatnych repo, standardowe apt)
############################
section "Aktualizacja systemu (apt update/upgrade)"
export DEBIAN_FRONTEND=noninteractive
apt update
apt -y upgrade

############################
# Instalacja pakietów
############################
section "Instalacja pakietów"
PKGS=(curl wget git jq tmux htop net-tools ufw nano network-manager linux-firmware magic-wormhole ca-certificates)
info "Instaluję: ${PKGS[*]}"
apt install -y "${PKGS[@]}"

############################
# NetworkManager
############################
section "NetworkManager"
systemctl enable --now NetworkManager
systemctl restart NetworkManager
if ! command -v nmcli >/dev/null 2>&1; then
  err "Polecenie 'nmcli' nie jest dostępne mimo instalacji network-manager. Sprawdź pakiety."
else
  ok "nmcli jest dostępne."
fi

############################
# Konto root i SSH
############################
section "Konto root i SSH"
# Bezpieczne tymczasowe hasło roota
if command -v openssl >/dev/null 2>&1; then
  TEMP_ROOT_PASS="$(openssl rand -base64 18)"
else
  # Silny fallback z /dev/urandom (litery/cyfry/symbole)
  TEMP_ROOT_PASS="$(tr -dc 'A-Za-z0-9@#%+=' </dev/urandom | head -c 18 || true)"
fi
if [[ -z "${TEMP_ROOT_PASS:-}" ]]; then
  TEMP_ROOT_PASS="Root$(date +%s)!"
fi

echo "root:${TEMP_ROOT_PASS}" | chpasswd

# Włącz logowanie root przez SSH (świadomie, możesz utwardzić później)
sed -i 's/^[#[:space:]]*PermitRootLogin .*/PermitRootLogin yes/' /etc/ssh/sshd_config
sed -i 's/^[#[:space:]]*PasswordAuthentication .*/PasswordAuthentication yes/' /etc/ssh/sshd_config
systemctl restart ssh
ok "Ustawiono tymczasowe hasło roota i włączono logowanie root przez SSH."

# Zapisz hasło do pliku tylko dla roota
SECRET_FILE="/root/tymczasowe-haslo-root"
umask 077
{
  echo "=== Quantus Setup Secrets ==="
  echo "Data: $(date)"
  echo "Tymczasowe hasło root: ${TEMP_ROOT_PASS}"
} > "$SECRET_FILE"
ok "Tymczasowe hasło roota zapisane w: $SECRET_FILE (chmod 600)."

############################
# Firewall UFW – tylko SSH
############################
section "Firewall (UFW)"
ufw allow 22/tcp
ufw --force enable
ok "UFW włączony i otwarty port 22/tcp (SSH)."

############################
# Tailscale
############################
section "Instalacja Tailscale"
curl -fsSL https://tailscale.com/install.sh | sh
systemctl enable --now tailscaled
ok "Zainstalowano i uruchomiono tailscaled."
info "Aby zalogować ten serwer do Twojej sieci Tailscale, wykonaj: ${BOLD}sudo tailscale up${RESET}"
info "Przykład: sudo tailscale up --ssh --advertise-tags=server --accept-routes"

############################
# Szybszy boot (bez czekania na Wi-Fi)
############################
if systemctl list-unit-files | grep -q '^NetworkManager-wait-online.service'; then
  systemctl disable NetworkManager-wait-online.service || true
  warn "Wyłączono NetworkManager-wait-online.service (szybszy boot, brak czekania na Wi-Fi)."
fi

############################
# Wi-Fi: skan i instrukcja
############################
section "Wi-Fi: skan i lista sieci"
# Czasem radio jest zablokowane (laptopy/miniPC) – spróbuj odblokować:
command -v rfkill >/dev/null 2>&1 && rfkill unblock wifi || true

if nmcli radio wifi >/dev/null 2>&1; then
  nmcli device wifi rescan || true
  nmcli device wifi list || true
  echo
  echo -e "${BOLD}📶 Połączenia Wi-Fi — połącz się komendą:${RESET}"
  echo -e "${GREEN}sudo nmcli device wifi connect \"NAZWA_SIECI\" password \"HASLO\"${RESET}"
  echo -e "Aby ponownie wyświetlić sieci: ${GREEN}sudo nmcli device wifi rescan && sudo nmcli device wifi list${RESET}"
else
  warn "Wygląda na to, że Wi-Fi nie jest obsługiwane przez nmcli na tym hoście."
fi

############################
# Diagnostyka
############################
section "Diagnostyka sieci"
info "Test połączenia z Internetem (ping 8.8.8.8, 3 pakiety):"
if ping -c 3 -W 3 8.8.8.8; then
  ok "Ping OK."
else
  warn "Ping nieudany – sprawdź połączenie sieciowe."
fi

# Wybierz ładne IP LAN: preferuj RFC1918 (192.168/10/172.16-31), pomiń 127.x i 100.x (Tailscale)
pick_lan_ip() {
  local ips token
  ips="$(hostname -I 2>/dev/null || true)"
  for token in $ips; do
    case "$token" in
      192.168.*|10.*|172.16.*|172.17.*|172.18.*|172.19.*|172.2[0-9].*|172.30.*|172.31.*) echo "$token"; return 0 ;;
    esac
  done
  # fallback: pierwszy nie-loopback
  for token in $ips; do
    [[ "$token" != 127.* ]] && echo "$token" && return 0
  done
  echo ""
}
LAN_BEST="$(pick_lan_ip)"

LAN_IPS="$(hostname -I 2>/dev/null || true)"
PUB_IP=""
for svc in "https://ifconfig.me" "https://ifconfig.co" "https://api.ipify.org"; do
  if PUB_IP="$(curl -fsS --max-time 4 "$svc" || true)"; then
    [[ -n "$PUB_IP" ]] && break
  fi
done

echo
echo -e "${BOLD}Adres(y) LAN:${RESET} ${LAN_IPS:-"(brak)"}"
echo -e "${BOLD}Publiczny IP (ISP):${RESET} ${PUB_IP:-"(nie udało się pobrać)"}"

echo
info "Nasłuchujące porty (LISTEN):"
if command -v ss >/dev/null 2>&1; then
  ss -tulpen || true
else
  netstat -tulnp || true
fi

############################
# Podsumowanie
############################
section "Podsumowanie instalacji"
INSTALLED_LIST="curl, wget, git, jq, tmux, htop, net-tools, ufw, nano, network-manager (nmcli), linux-firmware, magic-wormhole, tailscale, ca-certificates"
ok "Zainstalowane pakiety: ${INSTALLED_LIST}"
echo
echo -e "${BOLD}🔑 Tymczasowe hasło roota:${RESET} ${GREEN}${TEMP_ROOT_PASS}${RESET}"
echo -e "${YELLOW}➡ Natychmiast zmień hasło roota poleceniem:${RESET} ${GREEN}passwd${RESET}"
echo
if [[ -n "$LAN_BEST" ]]; then
  echo -e "${BOLD}SSH (LAN):${RESET} ssh root@${LAN_BEST}"
else
  echo -e "${BOLD}SSH (LAN):${RESET} brak wykrytego IP"
fi
[[ -n "$PUB_IP" ]] && echo -e "${BOLD}SSH (publiczny przez port-forwarding lub Tailscale):${RESET} ssh root@${PUB_IP}"
echo
echo -e "${BOLD}Tailscale — zaloguj serwer:${RESET} ${GREEN}sudo tailscale up${RESET}"
echo -e "Po zalogowaniu zobaczysz adres 100.x.x.x; możesz łączyć się: ${GREEN}ssh root@100.x.x.x${RESET}"
echo
echo -e "${BOLD}Wi-Fi — łączenie:${RESET} ${GREEN}sudo nmcli device wifi connect \"SSID\" password \"HASLO\"${RESET}"
echo -e "Lista sieci: ${GREEN}sudo nmcli device wifi rescan && sudo nmcli device wifi list${RESET}"
echo
ok "Gotowe! Log zapisany w: $LOGFILE"
