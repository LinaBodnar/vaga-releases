#!/bin/sh
# Ноутбук біля ваги (Linux Mint / Ubuntu): усе налаштувати й перевірити однією командою.
#
#   sudo sh vaga-laptop.sh          — налаштувати (Вага останньої версії, AnyDesk, ярлики, сон, Wi‑Fi) і перевірити
#   sudo sh vaga-laptop.sh check    — лише перевірити, нічого не змінюючи
#
# Можна запускати скільки завгодно разів: що вже зроблено, те пропускає. Дані Ваги (/var/lib/vaga) не чіпає.
# Наприкінці — звіт ✔/✘. Його можна сфотографувати або скопіювати й надіслати.
set -u

REPO=LinaBodnar/vaga-releases
MODE=${1:-fix}
FAILS=0
ok() { printf '  ✔ %s\n' "$*"; }
bad() {
  printf '  ✘ %s\n' "$*"
  FAILS=$((FAILS + 1))
}
info() { printf '  · %s\n' "$*"; }
step() { printf '\n▶ %s\n' "$*"; }

if [ "$(id -u)" != 0 ]; then
  echo "Запустіть так:  sudo sh $0 $*"
  exit 1
fi
case "$MODE" in fix | check) ;; *)
  echo "Невідомий режим: $MODE (можна: check)"
  exit 1
  ;;
esac

USER_NAME=${SUDO_USER:-$(logname 2>/dev/null || true)}
[ "$USER_NAME" = root ] && USER_NAME=
as_user() { sudo -u "$USER_NAME" env HOME="/home/$USER_NAME" "$@"; }
gs_get() { as_user dbus-launch gsettings get "$1" "$2" 2>/dev/null; }
desk_dir() { as_user xdg-user-dir DESKTOP 2>/dev/null || echo "/home/$USER_NAME/Desktop"; }

installed_version() { tr -d ' \r\n' < /opt/vaga/current/VERSION.txt 2>/dev/null; }
latest_version() {
  wget -qO- "https://api.github.com/repos/$REPO/releases/latest" 2>/dev/null |
    sed -n 's/.*"tag_name": *"v\([0-9][0-9.]*\)".*/\1/p' | head -n 1
}

# ======================= НАЛАШТУВАННЯ =======================
if [ "$MODE" = fix ]; then
  echo "== Налаштування ноутбука біля ваги =="

  step "Вага"
  LATEST=$(latest_version)
  CURRENT=$(installed_version)
  if [ -z "$LATEST" ]; then
    info "немає інтернету — версію не перевірено (встановлено: ${CURRENT:-нічого})"
  elif [ "$LATEST" = "$CURRENT" ]; then
    ok "уже стоїть остання версія $CURRENT"
  else
    info "завантажую $LATEST (зараз: ${CURRENT:-не встановлено})"
    TMP=$(mktemp -d)
    A="vaga-linux-x64-$LATEST.tar.gz"
    URL="https://github.com/$REPO/releases/download/v$LATEST"
    if wget -q -O "$TMP/$A" "$URL/$A" && wget -q -O "$TMP/$A.sha256" "$URL/$A.sha256" &&
      (cd "$TMP" && sha256sum -c "$A.sha256" >/dev/null); then
      tar -xzf "$TMP/$A" -C "$TMP"
      if [ -n "$CURRENT" ]; then sh "$TMP/vaga-$LATEST/install.sh" --update; else sh "$TMP/vaga-$LATEST/install.sh"; fi
    else
      bad "не вдалося завантажити або перевірити $A"
    fi
    rm -rf "$TMP"
  fi
  # Сон і кришка (install.sh робить це при першому встановленні; тут — на випадок, якщо хтось змінив).
  systemctl mask -q sleep.target suspend.target hibernate.target hybrid-sleep.target 2>/dev/null || true
  install -d /etc/systemd/logind.conf.d
  if ! grep -qs HandleLidSwitch=ignore /etc/systemd/logind.conf.d/vaga.conf; then
    printf '[Login]\nHandleLidSwitch=ignore\nHandleLidSwitchExternalPower=ignore\nHandleLidSwitchDocked=ignore\nIdleAction=ignore\n' \
      > /etc/systemd/logind.conf.d/vaga.conf
  fi

  step "AnyDesk"
  if ! command -v anydesk >/dev/null 2>&1; then
    install -d -m 755 /etc/apt/keyrings
    if wget -qO /etc/apt/keyrings/keys.anydesk.com.asc https://keys.anydesk.com/repos/DEB-GPG-KEY; then
      chmod a+r /etc/apt/keyrings/keys.anydesk.com.asc
      echo "deb [signed-by=/etc/apt/keyrings/keys.anydesk.com.asc] https://deb.anydesk.com all main" \
        > /etc/apt/sources.list.d/anydesk-stable.list
      apt-get update -qq || true
      DEBIAN_FRONTEND=noninteractive apt-get install -y -qq anydesk >/dev/null || bad "AnyDesk не встановився"
    else
      bad "немає інтернету — AnyDesk не встановлено"
    fi
  fi
  if command -v anydesk >/dev/null 2>&1; then
    systemctl enable -q --now anydesk 2>/dev/null || true
    ok "AnyDesk встановлено"
  fi
  # AnyDesk приймає підключення лише в сеансі Xorg (не Wayland).
  if [ -f /etc/gdm3/custom.conf ]; then sed -i 's/^#\?WaylandEnable=.*/WaylandEnable=false/' /etc/gdm3/custom.conf; fi
  if [ -d /etc/lightdm ]; then
    install -d /etc/lightdm/lightdm.conf.d
    printf '[Seat:*]\nuser-session=cinnamon\n' > /etc/lightdm/lightdm.conf.d/90-vaga-xorg.conf
  fi

  step "Вхід без пароля"
  # Після увімкнення ноутбук сам входить у робочий стіл (без екрана входу) — щоб AnyDesk і «Вага» були готові.
  # Пароль користувача лишається: він потрібен для sudo (встановлення, оновлення системи).
  if [ -n "$USER_NAME" ] && [ -d /etc/lightdm ]; then
    install -d /etc/lightdm/lightdm.conf.d
    printf '[Seat:*]\nautologin-user=%s\nautologin-user-timeout=0\n' "$USER_NAME" \
      > /etc/lightdm/lightdm.conf.d/91-vaga-autologin.conf
    getent group autologin >/dev/null || groupadd -r autologin
    usermod -aG autologin "$USER_NAME"
    ok "вхід без пароля для $USER_NAME (після перезавантаження)"
  elif [ -n "$USER_NAME" ] && [ -f /etc/gdm3/custom.conf ]; then
    sed -i '/^AutomaticLogin/d' /etc/gdm3/custom.conf
    sed -i "s/^\[daemon\]/[daemon]\nAutomaticLoginEnable=true\nAutomaticLogin=$USER_NAME/" /etc/gdm3/custom.conf
    ok "вхід без пароля для $USER_NAME (після перезавантаження)"
  fi

  step "Екран не гасне, не блокується, ноутбук не засинає"
  install -d /etc/dconf/profile /etc/dconf/db/local.d
  [ -f /etc/dconf/profile/user ] || printf 'user-db:user\n' > /etc/dconf/profile/user
  grep -q '^system-db:local' /etc/dconf/profile/user || echo 'system-db:local' >> /etc/dconf/profile/user
  cat > /etc/dconf/db/local.d/01-vaga-cinnamon <<'DCONF'
[org/cinnamon/desktop/session]
idle-delay=uint32 0

[org/cinnamon/desktop/screensaver]
lock-enabled=false
idle-activation-enabled=false

[org/cinnamon/settings-daemon/plugins/power]
sleep-display-ac=0
sleep-display-battery=0
sleep-inactive-ac-timeout=0
sleep-inactive-battery-timeout=0
lid-close-ac-action='nothing'
lid-close-battery-action='nothing'
idle-dim-battery=false
DCONF
  dconf update 2>/dev/null || true
  if [ -n "$USER_NAME" ]; then
    for k in org.cinnamon.desktop.session:idle-delay \
      org.cinnamon.desktop.screensaver:lock-enabled \
      org.cinnamon.desktop.screensaver:idle-activation-enabled \
      org.cinnamon.settings-daemon.plugins.power:sleep-display-ac \
      org.cinnamon.settings-daemon.plugins.power:sleep-display-battery \
      org.cinnamon.settings-daemon.plugins.power:sleep-inactive-ac-timeout \
      org.cinnamon.settings-daemon.plugins.power:sleep-inactive-battery-timeout \
      org.cinnamon.settings-daemon.plugins.power:lid-close-ac-action \
      org.cinnamon.settings-daemon.plugins.power:lid-close-battery-action; do
      as_user dbus-launch gsettings reset "${k%%:*}" "${k##*:}" 2>/dev/null || true
    done
  fi

  step "Мережа без перерв"
  # Енергозбереження Wi‑Fi може рвати зв'язок із бабусиним ноутбуком і камерою — вимикаємо.
  if [ -d /etc/NetworkManager/conf.d ]; then
    printf '[connection]\nwifi.powersave = 2\n' > /etc/NetworkManager/conf.d/90-vaga-wifi-powersave.conf
    ok "енергозбереження Wi‑Fi вимкнено (повністю — після перезавантаження)"
  fi
  if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q 'Status: active'; then
    ufw allow 3100/tcp >/dev/null && ok "брандмауер пропускає Вагу (порт 3100)"
  fi

  step "Час"
  timedatectl set-timezone Europe/Kyiv 2>/dev/null || true
  timedatectl set-ntp true 2>/dev/null || true

  step "Ярлики на робочому столі"
  if [ -n "$USER_NAME" ]; then
    DESK=$(desk_dir)
    install -d -o "$USER_NAME" "$DESK"
    for f in /usr/share/applications/vaga.desktop /usr/share/applications/anydesk.desktop; do
      [ -f "$f" ] || continue
      install -o "$USER_NAME" -m 755 "$f" "$DESK/$(basename "$f")"
      as_user dbus-launch gio set "$DESK/$(basename "$f")" metadata::trusted true 2>/dev/null || true
      ok "$(sed -n 's/^Name=//p' "$f" | head -n 1)"
    done
  fi
fi

# ======================= ПЕРЕВІРКА =======================
echo
echo "== Перевірка =="

step "Вага"
V=$(installed_version)
if systemctl is-active -q vaga-station; then ok "програма працює (версія ${V:-?})"; else bad "програма не працює: sudo systemctl status vaga-station"; fi
systemctl is-enabled -q vaga-station 2>/dev/null && ok "запускається сама після увімкнення" || bad "не запускається сама"
if wget -qO- http://127.0.0.1:3100/api/health 2>/dev/null | grep -q '"version"'; then ok "відповідає на http://127.0.0.1:3100"; else bad "не відповідає на порту 3100"; fi
LATEST=$(latest_version)
if [ -n "$LATEST" ] && [ -n "$V" ] && [ "$LATEST" != "$V" ]; then bad "є новіша версія $LATEST"; fi
if ss -ltn 2>/dev/null | grep -Eq '(0\.0\.0\.0|\*|\[::\]):3100 '; then ok "видно з інших комп'ютерів у мережі"; else bad "видно лише на цьому ноутбуці (немає VAGA_HOST=0.0.0.0)"; fi
systemctl is-active -q avahi-daemon && ok "адреса vaga.local працює" || bad "avahi-daemon не працює — vaga.local не відкриється"
[ -x /usr/local/bin/vaga-open ] && ok "відкривається окремим вікном (vaga-open)" || bad "немає vaga-open (стара версія)"
ls /dev/ttyUSB* /dev/ttyACM* >/dev/null 2>&1 && info "кабель ваги підключено: $(ls /dev/ttyUSB* /dev/ttyACM* 2>/dev/null | tr '\n' ' ')" ||
  info "кабель ваги (USB) зараз не підключено"

step "AnyDesk"
if command -v anydesk >/dev/null 2>&1; then
  ok "встановлено"
  systemctl is-active -q anydesk && ok "служба працює (підключення можливе й до входу в систему)" || bad "служба AnyDesk не працює"
  ID=$(anydesk --get-id 2>/dev/null || true)
  [ -n "$ID" ] && ok "ID для підключення: $ID" || info "ID: відкрийте AnyDesk, номер там"
  grep -qs '^deb .*deb.anydesk.com' /etc/apt/sources.list.d/anydesk-stable.list && ok "оновлюється разом із системою" || info "оновлення AnyDesk — лише вручну"
else
  bad "AnyDesk не встановлено"
fi
if [ -n "$USER_NAME" ]; then
  T=$(loginctl show-user "$USER_NAME" -p Display --value 2>/dev/null)
  T=$( [ -n "$T" ] && loginctl show-session "$T" -p Type --value 2>/dev/null)
  case "$T" in
    x11) ok "сеанс Xorg — AnyDesk бачить екран" ;;
    wayland) bad "сеанс Wayland — AnyDesk не побачить екран; перезавантажте ноутбук" ;;
    *) info "тип сеансу не визначено (${T:-немає входу})" ;;
  esac
fi

step "Вхід без пароля"
AUTO=$(sed -n 's/^autologin-user=//p' /etc/lightdm/lightdm.conf.d/91-vaga-autologin.conf 2>/dev/null)
[ -z "$AUTO" ] && AUTO=$(sed -n 's/^AutomaticLogin=//p' /etc/gdm3/custom.conf 2>/dev/null)
if [ -n "$AUTO" ]; then ok "після увімкнення входить сам ($AUTO), пароль не потрібен"; else bad "після увімкнення просить пароль"; fi

step "Не засинає й не гасне"
for t in sleep suspend hibernate hybrid-sleep; do
  [ "$(systemctl is-enabled $t.target 2>/dev/null)" = masked ] || bad "сон «$t» не вимкнено"
done
[ "$(systemctl is-enabled suspend.target 2>/dev/null)" = masked ] && ok "сон вимкнено на рівні системи"
grep -qs HandleLidSwitch=ignore /etc/systemd/logind.conf.d/vaga.conf && ok "закрита кришка нічого не робить" || bad "закрита кришка може приспати ноутбук"
if [ -n "$USER_NAME" ]; then
  chk() { # схема ключ очікуване опис
    v=$(gs_get "$1" "$2")
    if [ "$v" = "$3" ]; then ok "$4"; else bad "$4 (зараз: ${v:-невідомо})"; fi
  }
  chk org.cinnamon.desktop.session idle-delay 'uint32 0' "екран не вимикається від бездіяльності"
  chk org.cinnamon.desktop.screensaver lock-enabled false "екран не блокується"
  chk org.cinnamon.settings-daemon.plugins.power sleep-display-ac 0 "дисплей не гасне від мережі"
  chk org.cinnamon.settings-daemon.plugins.power sleep-display-battery 0 "дисплей не гасне від батареї"
  chk org.cinnamon.settings-daemon.plugins.power sleep-inactive-ac-timeout 0 "не засинає від мережі"
  chk org.cinnamon.settings-daemon.plugins.power sleep-inactive-battery-timeout 0 "не засинає від батареї"
  chk org.cinnamon.settings-daemon.plugins.power lid-close-ac-action "'nothing'" "кришка від мережі — нічого"
  chk org.cinnamon.settings-daemon.plugins.power lid-close-battery-action "'nothing'" "кришка від батареї — нічого"
fi
for ac in /sys/class/power_supply/A*/online; do
  [ -f "$ac" ] || continue
  [ "$(cat "$ac")" = 1 ] && ok "ноутбук від мережі (зарядка підключена)" || bad "ноутбук працює від батареї — підключіть зарядку"
done

step "Мережа"
[ -f /etc/NetworkManager/conf.d/90-vaga-wifi-powersave.conf ] && ok "енергозбереження Wi‑Fi вимкнено" || bad "Wi‑Fi може засинати (енергозбереження ввімкнене)"
info "адреса ноутбука в мережі: $(hostname -I 2>/dev/null | tr ' ' '\n' | grep -v ':' | head -n 3 | tr '\n' ' ')"
info "з бабусиного ноутбука: http://vaga.local:3100 (або адреса вище з :3100)"
wget -q --spider --timeout=10 https://api.github.com 2>/dev/null && ok "є інтернет (оновлення, Телеграм-бот, копії)" || bad "немає інтернету"

step "Час і диск"
[ "$(timedatectl show -p Timezone --value 2>/dev/null)" = Europe/Kyiv ] && ok "часовий пояс Київ" || bad "часовий пояс не Київ"
[ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" = yes ] && ok "годинник звірено з інтернетом" || info "годинник ще не звірено (без інтернету — нормально)"
FREE=$(df -Pm /var/lib 2>/dev/null | awk 'NR==2 {print $4}')
if [ -n "$FREE" ] && [ "$FREE" -ge 5000 ]; then ok "вільно на диску: $((FREE / 1024)) ГБ"; else bad "мало місця на диску: ${FREE:-?} МБ"; fi

echo
if [ "$FAILS" = 0 ]; then
  echo "✔ Усе гаразд."
else
  echo "✘ Проблем: $FAILS (рядки з ✘ вище)."
fi
[ "$MODE" = fix ] && echo "  Після першого налаштування перезавантажте ноутбук і запустіть ще раз: sudo sh $0 check"
exit 0
