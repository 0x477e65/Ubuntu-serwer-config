Automatyczny skrypt startowy dla **Ubuntu Server 22.04 LTS** na miniPC (np. Beelink).
Instaluje i konfiguruje kluczowe narzędzia do pracy, oraz zdalne zarządzanie:
`curl, wget, git, jq, tmux, htop, net-tools, ufw, nano, network-manager (nmcli), linux-firmware, magic-wormhole, tailscale`.

Skrypt:
- włącza tylko **port 22/tcp** w UFW (SSH),
- ustawia **tymczasowe hasło roota** i włącza logowanie przez SSH,
- uruchamia i restartuje **NetworkManager**,
- skanuje sieci **Wi-Fi** i podaje **gotową komendę** do połączenia,
- wykonuje testy (ping, IP LAN, IP publiczny, nasłuchujące porty),
- drukuje **podsumowanie** oraz zapisuje wszystko w **logu**.
---

## Wymagania
- Ubuntu Server 22.04 LTS (najlepiej wariant z **HWE kernel** na nowy sprzęt).
- Użytkownik z uprawnieniami do `sudo` (skrypt sam podniesie uprawnienia).
- Połączenie sieciowe (Ethernet lub możliwość połączenia z Wi-Fi).
---

## Szybki start (TL;DR)

```bash
# Pobierz skrypt do katalogu domowego
# Uruchom (sam użyje sudo jeśli potrzeba)
chmod +x ./start.sh
./start.sh
