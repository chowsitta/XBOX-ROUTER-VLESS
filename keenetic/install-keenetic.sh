#!/bin/sh
# ==============================================================================
# XBOX-ROUTER-VLESS — Installer for Keenetic Routers (Entware / OPKG)
# Tested on Keenetic Viva / Giga / Ultra / Hopper with OPKG on USB or internal
# ==============================================================================
set -eu

VLESS_URI="${VLESS_URI:-${1:-}}"
XBOX_TARGET="${XBOX_TARGET:-}"          # Example: 192.168.1.73/32 or 192.168.2.0/24 (dedicated Xbox Wi-Fi subnet)
ROUTE_MODE="${ROUTE_MODE:-full}"        # full (all Xbox traffic -> VLESS, CDN -> direct) | split
TUN_IFACE="tun-xbox"
ROUTE_TABLE="200"

if [ ! -d /opt/etc ]; then
  echo "Ошибка: Entware (OPKG) не найден (/opt/etc отсутствует)."
  echo "Установите компонент 'Поддержка открытых пакетов (OPKG)' в KeeneticOS и подключите USB-накопитель."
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

# Append /32 if user entered plain IP without CIDR
case "$XBOX_TARGET" in
  */*) ;;
  *) XBOX_TARGET="${XBOX_TARGET}/32" ;;
esac

echo "=== [1/4] Установка пакетов sing-box и ip-full через opkg ==="
opkg update
opkg install sing-box-go ip-full ca-certificates curl || opkg install sing-box ip-full ca-certificates curl

SINGBOX_BIN="$(command -v sing-box || echo /opt/bin/sing-box)"
if [ ! -x "$SINGBOX_BIN" ]; then
  echo "Ошибка: бинарник sing-box не найден после установки."
  exit 1
fi

echo "=== [2/4] Установка скриптов XBOX-ROUTER-VLESS ==="
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
mkdir -p /opt/etc/xbox-vless /opt/etc/sing-box /opt/bin /opt/etc/init.d

if [ -f "${SCRIPT_DIR}/../scripts/vless-to-singbox.sh" ]; then
  cp -f "${SCRIPT_DIR}/../scripts/vless-to-singbox.sh" /opt/etc/xbox-vless/vless-to-singbox.sh
else
  curl -fsSL "https://raw.githubusercontent.com/chowsitta/XBOX-ROUTER-VLESS/main/scripts/vless-to-singbox.sh" \
    -o /opt/etc/xbox-vless/vless-to-singbox.sh
fi
chmod +x /opt/etc/xbox-vless/vless-to-singbox.sh

cat > /opt/etc/xbox-vless/env.conf <<EOF
VLESS_URI='${VLESS_URI}'
XBOX_TARGET='${XBOX_TARGET}'
ROUTE_MODE='${ROUTE_MODE}'
TUN_IFACE='${TUN_IFACE}'
ROUTE_TABLE='${ROUTE_TABLE}'
EOF

ROUTE_MODE="${ROUTE_MODE}" INBOUND_MODE="tun" TUN_IFACE="${TUN_IFACE}" \
  /opt/etc/xbox-vless/vless-to-singbox.sh "${VLESS_URI}" /opt/etc/sing-box/config.json

echo "=== [3/4] Создание автозапуска /opt/etc/init.d/S99xbox-vless ==="
cat > /opt/etc/init.d/S99xbox-vless <<'EOF'
#!/bin/sh
CONF="/opt/etc/xbox-vless/env.conf"
SB_CONF="/opt/etc/sing-box/config.json"
PIDFILE="/opt/var/run/xbox-vless.pid"
SINGBOX="$(command -v sing-box || echo /opt/bin/sing-box)"

[ -f "$CONF" ] && . "$CONF"
TUN_IFACE="${TUN_IFACE:-tun-xbox}"
ROUTE_TABLE="${ROUTE_TABLE:-200}"

apply_routes() {
  # Wait up to 8s for tun interface
  i=0
  while [ $i -lt 16 ]; do
    ip link show "$TUN_IFACE" >/dev/null 2>&1 && break
    sleep 0.5 2>/dev/null || sleep 1
    i=$((i + 1))
  done
  ip link set dev "$TUN_IFACE" up 2>/dev/null || true
  ip route replace default dev "$TUN_IFACE" table "$ROUTE_TABLE"
  ip rule del from "$XBOX_TARGET" lookup "$ROUTE_TABLE" 2>/dev/null || true
  ip rule add from "$XBOX_TARGET" lookup "$ROUTE_TABLE" priority 100
  # Allow forwarding for tun interface
  iptables -C FORWARD -i "$TUN_IFACE" -j ACCEPT 2>/dev/null || iptables -I FORWARD 1 -i "$TUN_IFACE" -j ACCEPT
  iptables -C FORWARD -o "$TUN_IFACE" -j ACCEPT 2>/dev/null || iptables -I FORWARD 1 -o "$TUN_IFACE" -j ACCEPT
  iptables -t nat -C POSTROUTING -o "$TUN_IFACE" -j MASQUERADE 2>/dev/null || iptables -t nat -A POSTROUTING -o "$TUN_IFACE" -j MASQUERADE
}

clear_routes() {
  ip rule del from "$XBOX_TARGET" lookup "$ROUTE_TABLE" 2>/dev/null || true
  ip route flush table "$ROUTE_TABLE" 2>/dev/null || true
}

start() {
  mkdir -p /opt/var/run
  if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
    echo "xbox-vless already running (PID $(cat "$PIDFILE"))"
    return 0
  fi
  echo "Starting xbox-vless (${XBOX_TARGET} -> ${TUN_IFACE})..."
  "$SINGBOX" run -c "$SB_CONF" >/opt/var/log/xbox-vless.log 2>&1 &
  echo $! > "$PIDFILE"
  apply_routes
}

stop() {
  echo "Stopping xbox-vless..."
  clear_routes
  if [ -f "$PIDFILE" ]; then
    kill "$(cat "$PIDFILE")" 2>/dev/null || true
    rm -f "$PIDFILE"
  fi
}

case "${1:-}" in
  start) start ;;
  stop) stop ;;
  restart) stop; sleep 1; start ;;
  status)
    if [ -f "$PIDFILE" ] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; then
      echo "running (PID $(cat "$PIDFILE")), target=${XBOX_TARGET}, mode=${ROUTE_MODE}"
      ip rule show | grep "lookup ${ROUTE_TABLE}" || true
    else
      echo "stopped"
      exit 1
    fi
    ;;
  *) echo "Usage: $0 {start|stop|restart|status}" ;;
esac
EOF
chmod +x /opt/etc/init.d/S99xbox-vless

echo "=== [4/4] Установка утилиты управления /opt/bin/xbox-vless ==="
cat > /opt/bin/xbox-vless <<'EOF'
#!/bin/sh
set -eu
CONF="/opt/etc/xbox-vless/env.conf"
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
    /opt/etc/xbox-vless/vless-to-singbox.sh "${VLESS_URI}" /opt/etc/sing-box/config.json
  /opt/etc/init.d/S99xbox-vless restart
}

case "${1:-}" in
  set)
    [ -n "${2:-}" ] || { echo "Usage: xbox-vless set 'vless://...'"; exit 1; }
    VLESS_URI="$2"
    save_and_reload
    ;;
  target)
    [ -n "${2:-}" ] || { echo "Usage: xbox-vless target 192.168.1.73/32"; exit 1; }
    /opt/etc/init.d/S99xbox-vless stop
    case "$2" in */*) XBOX_TARGET="$2" ;; *) XBOX_TARGET="$2/32" ;; esac
    save_and_reload
    ;;
  mode)
    [ "${2:-}" = "full" ] || [ "${2:-}" = "split" ] || { echo "Usage: xbox-vless mode full|split"; exit 1; }
    ROUTE_MODE="$2"
    save_and_reload
    ;;
  status|start|stop|restart)
    /opt/etc/init.d/S99xbox-vless "$1"
    ;;
  log)
    tail -n 50 /opt/var/log/xbox-vless.log
    ;;
  *)
    echo "Управление XBOX-ROUTER-VLESS (Keenetic):"
    echo "  xbox-vless set 'vless://...'     — сменить VLESS-ссылку"
    echo "  xbox-vless target 192.168.2.0/24 — сменить IP Xbox или Wi-Fi подсеть"
    echo "  xbox-vless mode full|split       — весь трафик Xbox или только домены Xbox"
    echo "  xbox-vless status|restart|stop   — управление службой"
    echo "  xbox-vless log                   — посмотреть логи"
    ;;
esac
EOF
chmod +x /opt/bin/xbox-vless

/opt/etc/init.d/S99xbox-vless restart
echo ""
echo "Готово! Трафик ${XBOX_TARGET} теперь идёт через VLESS (а скачивание игр с CDN — напрямую)."
echo "На Xbox поставьте DNS: Автоматически (или адрес роутера) и перезагрузите приставку."
