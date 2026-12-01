# 📡 XBOX-ROUTER-VLESS

[Русский](README.md) | **English**

Zero-Python router toolkit for **Keenetic (Entware/OPKG)** and **OpenWrt** that converts any standard `vless://...` URI into an Xbox-optimized `sing-box` tunnel — routing **only your Xbox** or a **dedicated Wi-Fi subnet** through the selected country while keeping home traffic untouched and game downloads at full ISP speed.

---

## ✨ Features
- **Accepts standard `vless://` links** (VLESS + Reality, VLESS + TLS + WS / gRPC / TCP, `xtls-rprx-vision`) using pure POSIX `sh`.
- **Two routing modes:**
  - `full` *(default)* — routes all Xbox / dedicated Wi-Fi traffic (TCP + UDP) through VLESS, **while bypassing Microsoft/Akamai game download CDNs** (`assets1/2.xboxlive.com`, `xvcf1/2.xboxlive.com`, `dlassets*.xboxlive.com`, `dl.delivery.mp.microsoft.com`) for full-speed downloads.
  - `split` — routes only Xbox / Microsoft / game-publisher domains through VLESS.
- **No DNS / IPv6 leaks:** forces `ipv4_only` DNS inside `sing-box`.
- **One-line CLI (`xbox-vless`)** to switch servers, target IP/subnet, or routing mode anytime.

---

## 🟦 Step-by-Step Setup on Keenetic (Entware / OPKG)

1. **Prepare a USB flash drive:** format it as **`ext4`**, create an **`install`** folder at the root, and place the Entware installer archive inside (e.g. `mipsel-installer.tar.gz` for Viva/Giga/Ultra/Hopper, or `aarch64-installer.tar.gz` for ARM64 models).
2. **Enable OPKG on Keenetic:** go to *Management → System Settings → Component options*, install **OPKG support**, then enable OPKG on your USB drive and wait 2–3 minutes for Entware to initialize.
3. **Connect via SSH (port 222):** open PowerShell/Terminal and run:
   ```powershell
   ssh root@192.168.1.1 -p 222
   ```
   Type `yes` on the fingerprint prompt, then enter the default password `keenetic` *(characters are hidden while typing)*.
4. **Run the installer** (one command at a time):
   ```sh
   opkg update && opkg install curl
   curl -fsSL https://raw.githubusercontent.com/chowsitta/XBOX-ROUTER-VLESS/main/keenetic/install-keenetic.sh -o /tmp/install-keenetic.sh
   sh /tmp/install-keenetic.sh
   ```
   When prompted, paste your `vless://...` link and enter either your Xbox static LAN IP (e.g. `192.168.1.73`) or your dedicated Xbox Wi-Fi subnet (e.g. `192.168.2.0/24`).
5. **Verify:** run `xbox-vless status` (should print `running`).

---

## 🟧 OpenWrt (22.03 / 23.05 / 24.10)
```sh
opkg update && opkg install curl
curl -fsSL https://raw.githubusercontent.com/chowsitta/XBOX-ROUTER-VLESS/main/openwrt/install-openwrt.sh -o /tmp/install-openwrt.sh
sh /tmp/install-openwrt.sh
```

---

## 🛠 Management CLI
```sh
xbox-vless set 'vless://...'       # change VLESS URI / country
xbox-vless target 192.168.2.0/24   # change Xbox IP or dedicated Wi-Fi subnet
xbox-vless mode full|split         # switch full tunnel vs Xbox-domains-only
xbox-vless status|restart|stop     # manage service
xbox-vless log                     # view logs
```

On the Xbox itself, set **DNS: Automatic** and restart the console (*Alternate MAC address → Clear → Restart*).
