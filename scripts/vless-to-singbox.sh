#!/bin/sh
# ==============================================================================
# vless-to-singbox.sh — Pure POSIX sh converter: vless:// URI -> sing-box JSON
# Tuned for Xbox consoles (IPv4-only DNS, direct CDN game downloads, UDP+TCP)
# Works on Keenetic (Entware/OPKG) and OpenWrt with zero Python dependencies.
# ==============================================================================
set -eu

VLESS_URI="${1:-}"
OUTPUT_FILE="${2:-/opt/etc/sing-box/config.json}"
ROUTE_MODE="${ROUTE_MODE:-full}"       # full (all Xbox traffic -> VLESS, CDN -> direct) | split (only Xbox domains -> VLESS)
TUN_IFACE="${TUN_IFACE:-tun-xbox}"
TUN_ADDR="${TUN_ADDR:-172.19.0.1/30}"
TPROXY_PORT="${TPROXY_PORT:-12345}"
INBOUND_MODE="${INBOUND_MODE:-tun}"    # tun | tproxy
MTU="${MTU:-1400}"

if [ -z "$VLESS_URI" ]; then
  echo "Usage: $0 'vless://uuid@host:port?...' [output.json]" >&2
  exit 1
fi

case "$VLESS_URI" in
  vless://*) ;;
  *) echo "Error: URL must start with vless://" >&2; exit 1 ;;
esac

urldecode() {
  printf '%s' "$1" | awk '
    BEGIN {
      for (i = 0; i < 256; i++) hex[sprintf("%02X", i)] = sprintf("%c", i)
      for (i = 0; i < 256; i++) hex[sprintf("%02x", i)] = sprintf("%c", i)
    }
    {
      gsub(/\+/, " ")
      out = ""
      n = length($0)
      for (i = 1; i <= n; i++) {
        c = substr($0, i, 1)
        if (c == "%" && i + 2 <= n) {
          code = substr($0, i + 1, 2)
          if (code in hex) {
            out = out hex[code]
            i += 2
            continue
          }
        }
        out = out c
      }
      print out
    }
  '
}

json_escape() {
  printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'
}

# Strip vless:// and fragment (#tag)
BODY="${VLESS_URI#vless://}"
BODY="${BODY%%#*}"

# Split authority and query
AUTH="${BODY%%\?*}"
QUERY=""
if [ "$AUTH" != "$BODY" ]; then
  QUERY="${BODY#*\?}"
fi

UUID="${AUTH%%@*}"
HOSTPORT="${AUTH#*@}"

# Support IPv6 [::1]:443 or host:443
case "$HOSTPORT" in
  \[*\]:*)
    SERVER="${HOSTPORT#\[}"
    SERVER="${SERVER%%\]*}"
    PORT="${HOSTPORT##*:}"
    ;;
  *)
    SERVER="${HOSTPORT%:*}"
    PORT="${HOSTPORT##*:}"
    ;;
esac

if [ -z "$UUID" ] || [ -z "$SERVER" ] || [ -z "$PORT" ]; then
  echo "Error: failed to parse UUID, server, or port from VLESS URI" >&2
  exit 1
fi

# Parse query parameters
get_param() {
  key="$1"
  default="${2:-}"
  val="$(printf '%s' "$QUERY" | awk -v k="$key" -F'&' '
    {
      for (i = 1; i <= NF; i++) {
        eq = index($i, "=")
        if (eq > 0 && substr($i, 1, eq - 1) == k) {
          print substr($i, eq + 1)
          exit
        }
      }
    }
  ')"
  if [ -z "$val" ]; then
    printf '%s' "$default"
  else
    urldecode "$val"
  fi
}

SECURITY="$(get_param security none)"
NET_TYPE="$(get_param type tcp)"
FLOW="$(get_param flow "")"
SNI="$(get_param sni "$SERVER")"
FP="$(get_param fp chrome)"
PBK="$(get_param pbk "")"
SID="$(get_param sid "")"
WS_PATH="$(get_param path "/")"
WS_HOST="$(get_param host "$SNI")"
GRPC_SVC="$(get_param serviceName "")"

# Build TLS block
TLS_BLOCK=""
if [ "$SECURITY" = "reality" ]; then
  TLS_BLOCK="$(cat <<EOF
      "tls": {
        "enabled": true,
        "server_name": "$(json_escape "$SNI")",
        "utls": {
          "enabled": true,
          "fingerprint": "$(json_escape "$FP")"
        },
        "reality": {
          "enabled": true,
          "public_key": "$(json_escape "$PBK")",
          "short_id": "$(json_escape "$SID")"
        }
      }
EOF
)"
elif [ "$SECURITY" = "tls" ]; then
  TLS_BLOCK="$(cat <<EOF
      "tls": {
        "enabled": true,
        "server_name": "$(json_escape "$SNI")",
        "utls": {
          "enabled": true,
          "fingerprint": "$(json_escape "$FP")"
        }
      }
EOF
)"
fi

# Build Transport block
TRANSPORT_BLOCK=""
if [ "$NET_TYPE" = "ws" ]; then
  TRANSPORT_BLOCK="$(cat <<EOF
      "transport": {
        "type": "ws",
        "path": "$(json_escape "$WS_PATH")",
        "headers": {
          "Host": "$(json_escape "$WS_HOST")"
        }
      }
EOF
)"
elif [ "$NET_TYPE" = "grpc" ]; then
  TRANSPORT_BLOCK="$(cat <<EOF
      "transport": {
        "type": "grpc",
        "service_name": "$(json_escape "$GRPC_SVC")"
      }
EOF
)"
fi

# Optional fields inside vless outbound
EXTRA_FIELDS=""
if [ -n "$FLOW" ]; then
  EXTRA_FIELDS="${EXTRA_FIELDS},
      \"flow\": \"$(json_escape "$FLOW")\""
fi
if [ -n "$TLS_BLOCK" ]; then
  EXTRA_FIELDS="${EXTRA_FIELDS},
${TLS_BLOCK}"
fi
if [ -n "$TRANSPORT_BLOCK" ]; then
  EXTRA_FIELDS="${EXTRA_FIELDS},
${TRANSPORT_BLOCK}"
fi

# Build Inbound block
if [ "$INBOUND_MODE" = "tproxy" ]; then
  INBOUND_BLOCK="$(cat <<EOF
    {
      "type": "tproxy",
      "tag": "tproxy-in",
      "listen": "::",
      "listen_port": ${TPROXY_PORT},
      "sniff": true,
      "sniff_override_destination": true
    }
EOF
)"
else
  INBOUND_BLOCK="$(cat <<EOF
    {
      "type": "tun",
      "tag": "tun-in",
      "interface_name": "${TUN_IFACE}",
      "inet4_address": "${TUN_ADDR}",
      "mtu": ${MTU},
      "auto_route": false,
      "strict_route": false,
      "stack": "system",
      "sniff": true,
      "sniff_override_destination": true
    }
EOF
)"
fi

# Route rules depending on mode
if [ "$ROUTE_MODE" = "split" ]; then
  ROUTE_FINAL="direct"
  EXTRA_ROUTE_RULES='
      {
        "domain_suffix": [
          "xbox.com", "xboxlive.com", "xboxservices.com", "xboxab.com", "xboxab.net",
          "xboxgamestudios.com", "xboxgamepass.com", "gamepass.com",
          "live.com", "live.net", "microsoft.com", "microsoftonline.com",
          "msauth.net", "msftauth.net", "msftconnecttest.com", "msftncsi.com",
          "s-microsoft.com", "windows.com", "windows.net", "msn.com", "bing.com",
          "minecraft.net", "minecraftservices.com", "minecraft-services.net", "mojang.com",
          "ea.com", "ubisoft.com", "activision.com", "blizzard.com", "battle.net",
          "epicgames.com", "rockstargames.com", "roblox.com", "wbgames.com"
        ],
        "outbound": "vless-out"
      },'
else
  ROUTE_FINAL="vless-out"
  EXTRA_ROUTE_RULES=""
fi

mkdir -p "$(dirname "$OUTPUT_FILE")"

cat > "$OUTPUT_FILE" <<EOF
{
  "log": {
    "level": "warn",
    "timestamp": true
  },
  "dns": {
    "servers": [
      {
        "tag": "dns-proxy",
        "address": "https://1.1.1.1/dns-query",
        "address_resolver": "dns-bootstrap",
        "strategy": "ipv4_only",
        "detour": "vless-out"
      },
      {
        "tag": "dns-direct",
        "address": "1.1.1.1",
        "strategy": "ipv4_only",
        "detour": "direct"
      },
      {
        "tag": "dns-bootstrap",
        "address": "1.1.1.1",
        "strategy": "ipv4_only",
        "detour": "direct"
      }
    ],
    "rules": [
      {
        "domain_suffix": [
          "assets1.xboxlive.com",
          "assets2.xboxlive.com",
          "xvcf1.xboxlive.com",
          "xvcf2.xboxlive.com",
          "d1.xboxlive.com",
          "d2.xboxlive.com",
          "dlassets.xboxlive.com",
          "dlassets2.xboxlive.com",
          "dl.delivery.mp.microsoft.com",
          "tlu.dl.delivery.mp.microsoft.com",
          "download.windowsupdate.com",
          "download.microsoft.com",
          "msdl.microsoft.com"
        ],
        "server": "dns-direct"
      }
    ],
    "final": "dns-proxy",
    "strategy": "ipv4_only"
  },
  "inbounds": [
${INBOUND_BLOCK}
  ],
  "outbounds": [
    {
      "type": "vless",
      "tag": "vless-out",
      "server": "$(json_escape "$SERVER")",
      "server_port": ${PORT},
      "uuid": "$(json_escape "$UUID")",
      "packet_encoding": "xudp"${EXTRA_FIELDS}
    },
    {
      "type": "direct",
      "tag": "direct"
    },
    {
      "type": "block",
      "tag": "block"
    },
    {
      "type": "dns",
      "tag": "dns-out"
    }
  ],
  "route": {
    "auto_detect_interface": true,
    "rules": [
      {
        "protocol": "dns",
        "outbound": "dns-out"
      },
      {
        "ip_is_private": true,
        "outbound": "direct"
      },
      {
        "domain_suffix": [
          "assets1.xboxlive.com",
          "assets2.xboxlive.com",
          "xvcf1.xboxlive.com",
          "xvcf2.xboxlive.com",
          "d1.xboxlive.com",
          "d2.xboxlive.com",
          "dlassets.xboxlive.com",
          "dlassets2.xboxlive.com",
          "dl.delivery.mp.microsoft.com",
          "tlu.dl.delivery.mp.microsoft.com",
          "download.windowsupdate.com",
          "download.microsoft.com",
          "msdl.microsoft.com"
        ],
        "outbound": "direct"
      },${EXTRA_ROUTE_RULES}
      {
        "network": "udp",
        "port": 443,
        "outbound": "block"
      }
    ],
    "final": "${ROUTE_FINAL}"
  }
}
EOF

echo "Generated sing-box config at ${OUTPUT_FILE} (server=${SERVER}:${PORT}, security=${SECURITY}, type=${NET_TYPE}, mode=${ROUTE_MODE})"
