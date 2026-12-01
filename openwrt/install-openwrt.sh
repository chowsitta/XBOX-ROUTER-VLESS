#!/bin/sh
# ==============================================================================
# XBOX-ROUTER-VLESS — Installer for OpenWrt 22.03 / 23.05 / 24.10
# ==============================================================================
set -eu

VLESS_URI="${VLESS_URI:-${1:-}}"
XBOX_TARGET="${XBOX_TARGET:-}"          # Example: 192.168.1.73/32 or 192.168.2.0/24 (dedicated Xbox Wi-Fi)
ROUTE_MODE="${ROUTE_MODE:-full}"        # full | split
TUN_IFACE="tun-xbox"
ROUTE_TABLE="200"

if [ ! -f /etc/openwrt_release ]; then
  echo "Ошибка: этот скрипт предназначен для OpenWrt."
  exit 1
fi

if [ -z "$VLESS_URI" ]; then
  printf "Вставьте вашу vless:// ссылку: "
  read -r VLESS_URI
fi

if [ -z "$XBOX_TARGET" ]; then
  printf "Укажите IP Xbox или подсеть отдельного Wi-Fi (напр. 192.168.1.73/32 или 192.168.2.0/24): "
  read -r XBOX_TARGET
fi

case "$XBOX_TARGET" in
  */*) ;;
  *) XBOX_TARGET="${XBOX_TARGET}/32" ;;
esac

echo "=== [1/4] Установка sing-box, kmod-tun, ip-full ==="
opkg update
opkg install sing-box kmod-tun ip-full ca-bundle curl

echo "=== [2/4] Установка скриптов XBOX-ROUTER-VLESS ==="
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
mkdir -p /etc/xbox-vless /etc/sing-box

if [ -f "${SCRIPT_DIR}/../scripts/vless-to-singbox.sh" ]; then
  cp -f "${SCRIPT_DIR}/../scripts/vless-to-singbox.sh" /etc/xbox-vless/vless-to-singbox.sh
else
  curl -fsSL "https://raw.githubusercontent.com/chowsitta/XBOX-ROUTER-VLESS/main/scripts/vless-to-singbox.sh" \
    -o /etc/xbox-vless/vless-to-singbox.sh
fi
chmod +x /etc/xbox-vless/vless-to-singbox.sh

cat > /etc/xbox-vless/env.conf <<EOF
VLESS_URI='${VLESS_URI}'
XBOX_TARGET='${XBOX_TARGET}'
ROUTE_MODE='${ROUTE_MODE}'
TUN_IFACE='${TUN_IFACE}'
ROUTE_TABLE='${ROUTE_TABLE}'
EOF

ROUTE_MODE="${ROUTE_MODE}" INBOUND_MODE="tun" TUN_IFACE="${TUN_IFACE}" \
  /etc/xbox-vless/vless-to-singbox.sh "${VLESS_URI}" /etc/sing-box/config.json

echo "=== [3/4] Создание procd-сервиса /etc/init.d/xbox-vless ==="
cat > /etc/init.d/xbox-vless <<'EOF'
#!/bin/sh /etc/rc.common
START=99
STOP=10
USE_PROCD=1

CONF="/etc/xbox-vless/env.conf"
SB_CONF="/etc/sing-box/config.json"

start_service() {
  [ -f "$CONF" ] && . "$CONF"
  TUN_IFACE="${TUN_IFACE:-tun-xbox}"
  ROUTE_TABLE="${ROUTE_TABLE:-200}"

  procd_open_instance
  procd_set_param command /usr/bin/sing-box run -c "$SB_CONF"
  procd_set_param respawn
  procd_set_param stdout 1
  procd_set_param stderr 1
  procd_close_instance

  # Apply policy routing once tun interface comes up
  (
    i=0
    while [ $i -lt 20 ]; do
      ip link show "$TUN_IFACE" >/dev/null 2>&1 && break
      sleep 1
      i=$((i + 1))
    done
    ip link set dev "$TUN_IFACE" up 2>/dev/null || true
    ip route replace default dev "$TUN_IFACE" table "$ROUTE_TABLE"
    ip rule del from "$XBOX_TARGET" lookup "$ROUTE_TABLE" 2>/dev/null || true
    ip rule add from "$XBOX_TARGET" lookup "$ROUTE_TABLE" priority 100
    if command -v nft >/dev/null 2>&1; then
      nft add table inet xbox_vless 2>/dev/null || true
      nft add chain inet xbox_vless forward '{ type filter hook forward priority 0; policy accept; }' 2>/dev/null || true
      nft add chain inet xbox_vless postrouting '{ type nat hook postrouting priority 100; policy accept; }' 2>/dev/null || true
      nft flush table inet xbox_vless 2>/dev/null || true
      nft add rule inet xbox_vless postrouting oifname "$TUN_IFACE" masquerade
    fi
  ) &
}

stop_service() {
  [ -f "$CONF" ] && . "$CONF"
  ROUTE_TABLE="${ROUTE_TABLE:-200}"
  ip rule del from "$XBOX_TARGET" lookup "$ROUTE_TABLE" 2>/dev/null || true
  ip route flush table "$ROUTE_TABLE" 2>/dev/null || true
  nft delete table inet xbox_vless 2>/dev/null || true
}
EOF
chmod +x /etc/init.d/xbox-vless

echo "=== [4/4] Установка утилиты управления /usr/bin/xbox-vless ==="
cat > /usr/bin/xbox-vless <<'EOF'
#!/bin/sh
set -eu
CONF="/etc/xbox-vless/env.conf"
. "$CONF"

save_and_reload() {
  cat > "$CONF" <<EOC
VLESS_URI='${VLESS_URI}'
XBOX_TARGET='${XBOX_TARGET}'
ROUTE_MODE='${ROUTE_MODE}'
TUN_IFACE='${TUN_IFACE}'
ROUTE_TABLE='${ROUTE_TABLE}'
EOC
  ROUTE_MODE="${ROUTE_MODE}" INBOUND_MODE="tun" TUN_IFACE="${TUN_IFACE}" \
    /etc/xbox-vless/vless-to-singbox.sh "${VLESS_URI}" /etc/sing-box/config.json
  /etc/init.d/xbox-vless restart
}

case "${1:-}" in
  set)
    [ -n "${2:-}" ] || { echo "Usage: xbox-vless set 'vless://...'"; exit 1; }
    VLESS_URI="$2"
    save_and_reload
    ;;
  target)
    [ -n "${2:-}" ] || { echo "Usage: xbox-vless target 192.168.1.73/32"; exit 1; }
    /etc/init.d/xbox-vless stop
    case "$2" in */*) XBOX_TARGET="$2" ;; *) XBOX_TARGET="$2/32" ;; esac
    save_and_reload
    ;;
  mode)
    [ "${2:-}" = "full" ] || [ "${2:-}" = "split" ] || { echo "Usage: xbox-vless mode full|split"; exit 1; }
    ROUTE_MODE="$2"
    save_and_reload
    ;;
  start|stop|restart|status)
    /etc/init.d/xbox-vless "$1"
    ;;
  log)
    logread -e sing-box | tail -n 50
    ;;
  *)
    echo "Управление XBOX-ROUTER-VLESS (OpenWrt):"
    echo "  xbox-vless set 'vless://...'     — сменить VLESS-ссылку"
    echo "  xbox-vless target 192.168.2.0/24 — сменить IP Xbox или Wi-Fi подсеть"
    echo "  xbox-vless mode full|split       — весь трафик Xbox или только домены Xbox"
    echo "  xbox-vless status|restart|stop   — управление службой"
    echo "  xbox-vless log                   — посмотреть логи"
    ;;
esac
EOF
chmod +x /usr/bin/xbox-vless

/etc/init.d/xbox-vless enable
/etc/init.d/xbox-vless restart
echo ""
echo "Готово! Трафик ${XBOX_TARGET} теперь идёт через VLESS (а скачивание игр с CDN — напрямую)."
