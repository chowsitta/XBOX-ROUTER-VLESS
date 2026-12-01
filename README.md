# 📡 XBOX-ROUTER-VLESS

**Русский** | [English](README_EN.md)

Набор скриптов для роутеров **Keenetic (Entware/OPKG)** и **OpenWrt**, который принимает обычную `vless://...` ссылку и раздаёт «правильный» интернет нужной страны **только на Xbox** или **на отдельную Wi-Fi сеть** (например, `Xbox-Turkey`), не затрагивая остальные устройства дома.

---

## ✨ Особенности
- **Принимает обычные `vless://` ссылки** (VLESS + Reality, VLESS + TLS + WS / gRPC / TCP, `xtls-rprx-vision`) — без ручного редактирования JSON, работает на чистом POSIX `sh` без Python.
- **2 режима маршрутизации:**
  - `full` *(по умолчанию)* — **весь** трафик Xbox (или отдельной Wi-Fi сети) идёт через VLESS (TCP + UDP), **кроме CDN скачивания игр** (`assets1/2.xboxlive.com`, `xvcf1/2.xboxlive.com`, `dlassets*.xboxlive.com`, `dl.delivery.mp.microsoft.com`), которые идут напрямую на полной скорости провайдера!
  - `split` — через VLESS идут только домены Xbox / Microsoft / издателей игр.
- **Защита от утечек DNS и IPv6:** весь DNS для Xbox идёт через `sing-box` (`ipv4_only`), регион не слетает.
- **Удобная команда `xbox-vless`** прямо в SSH роутера: смена ссылки, смена IP/подсети или режима одной командой.

---

## 🟦 Установка на Keenetic (Viva / Giga / Ultra / Hopper)

### Шаг 1. Включите OPKG (Entware) на роутере
1. В веб-интерфейсе Keenetic откройте *Управление → Настройки системы → Изменить набор компонентов*.
2. Установите компонент **«Поддержка открытых пакетов (OPKG)»**.
3. Подключите любую USB-флешку (формат `ext4`), выберите её в *Приложения → OPKG* и дождитесь установки Entware.
4. Зайдите на роутер по SSH на порт `222` (`ssh root@192.168.1.1 -p 222`, пароль `keenetic`).

### Шаг 2. Выберите, куда раздавать VLESS
- **Вариант А — только на Xbox (по IP):** в *Списки клиентов* закрепите за Xbox постоянный IP (например, `192.168.1.73`).
- **Вариант Б — отдельная Wi-Fi сеть (например, `Xbox-Turkey`):** в *Мои сети и Wi-Fi → Сегменты* создайте новый сегмент Wi-Fi (например, с подсетью `192.168.2.0/24`). Всё, что подключится к этому Wi-Fi (Xbox, PS5, ТВ, телефон), автоматически выйдет через VLESS!

### Шаг 3. Запустите установку
```sh
opkg update && opkg install curl
curl -fsSL https://raw.githubusercontent.com/chowsitta/XBOX-ROUTER-VLESS/main/keenetic/install-keenetic.sh -o /tmp/install-keenetic.sh
sh /tmp/install-keenetic.sh
```
Скрипт спросит вашу `vless://...` ссылку и IP Xbox (`192.168.1.73/32`) или подсеть отдельного Wi-Fi (`192.168.2.0/24`).

---

## 🟧 Установка на OpenWrt (22.03 / 23.05 / 24.10)

Зайдите по SSH на роутер (`ssh root@192.168.1.1`) и выполните:
```sh
opkg update && opkg install curl
curl -fsSL https://raw.githubusercontent.com/chowsitta/XBOX-ROUTER-VLESS/main/openwrt/install-openwrt.sh -o /tmp/install-openwrt.sh
sh /tmp/install-openwrt.sh
```

---

## 🛠 Команды управления (Keenetic и OpenWrt)

```sh
xbox-vless set 'vless://...'       # сменить VLESS-ссылку (сервер/страну)
xbox-vless target 192.168.2.0/24   # переключить на подсеть Wi-Fi или IP Xbox
xbox-vless mode full               # весь трафик через VLESS (кроме CDN игр)
xbox-vless mode split              # только домены Xbox/Microsoft через VLESS
xbox-vless status                  # проверить статус и маршруты
xbox-vless restart                 # перезапустить
xbox-vless log                     # посмотреть логи
```

### Настройка на Xbox
На самой консоли поставьте **DNS: Автоматически** (ручной DNS больше не нужен — роутер сам проксирует DNS и трафик Xbox), отключите IPv6 на роутере и перезагрузите Xbox.
