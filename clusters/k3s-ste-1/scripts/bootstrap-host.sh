#!/usr/bin/env bash
# Host bootstrap for k3s-ste-1: MacBook Pro 15" 2017 (MacBookPro14,3) running
# Ubuntu Server 26.04 LTS amd64, installed with the standard installer.
# Replaces the former cloud-init user-data. Run as root from a copy of
# clusters/k3s-ste-1/ (runbook P0.14), before install-k3s.sh, in a transient
# systemd unit so an SSH drop (e.g. a udev/systemd upgrade touching the NIC)
# cannot kill it halfway:
#   sudo systemd-run --unit=bootstrap-host --property=Type=oneshot \
#     --property=RemainAfterExit=yes /home/niklas/k3s-ste-1/scripts/bootstrap-host.sh
#   journalctl -u bootstrap-host -f
#
# Idempotent: every file is only rewritten when its content differs, and a
# second run changes nothing. Reboot after the first run (new kernel, Wi-Fi
# module blacklist, swap file gone).
#
# Lessons kept from the first attempt on 2026-12-13: no apt before the clock
# is synced, and apt timers / unattended-upgrades are paused while this script
# upgrades, so two package runs never race.
set -euo pipefail

admin_user=niklas
admin_key="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIveS+0VyQkUC+y/FECgIGPxphMoO+2/Khoy7vR4LzDn"
fqdn=k3s-ste-1.ste.949x.net
short=k3s-ste-1
timezone=Europe/Zurich
packages=(nfs-common sqlite3 smartmontools nvme-cli jq curl unattended-upgrades
  mbpfan lm-sensors upower)
# age comes from the upstream release, not apt: the state backup recipient is
# post-quantum (age1pq1..., plan "State backup protection") and needs
# age >= 1.3; Ubuntu 26.04 ships 1.2.1. Update AGE_SHA256_AMD64 together with
# AGE_VERSION: Renovate only bumps the version, and a stale checksum makes this
# script fail. Checksum = SHA-256 of age-<version>-linux-amd64.tar.gz, checked
# against the GitHub release asset digest.
AGE_VERSION=v1.4.0 # renovate:github-releases depName=FiloSottile/age
AGE_SHA256_AMD64=63d2f666efd5456eff86c956449ecb322f2b6eb6c5a5af4714ebb318650867cd
apt_timers=(apt-daily.timer apt-daily-upgrade.timer)

log() { printf '==> %s\n' "$*"; }
die() { printf 'FAIL %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "run as root (sudo)"
# shellcheck disable=SC1091
. /etc/os-release
[ "${ID:-}" = ubuntu ] || die "expected Ubuntu, found ${ID:-unknown}"
[ "$(uname -m)" = x86_64 ] || die "expected x86_64, found $(uname -m)"
# systemd sets INVOCATION_ID for every unit; without it we run in a terminal.
if [ -z "${INVOCATION_ID:-}" ]; then
  printf 'NOTE not running in a systemd unit: an SSH drop during the upgrade kills this run.\n' >&2
  printf '     Prefer: systemd-run --unit=bootstrap-host --property=Type=oneshot --property=RemainAfterExit=yes %s\n' "$(readlink -f "$0")" >&2
fi

# put PATH MODE: write stdin to PATH only if the content differs.
# Sets `changed` to 1 when the file was (re)written, else 0, and counts
# every change in `writes` for the summary.
changed=0
writes=0
put() {
  local path=$1 mode=$2 tmp
  tmp="$(mktemp)"
  cat >"$tmp"
  if [ -f "$path" ] && cmp -s "$tmp" "$path"; then
    rm -f "$tmp"
    changed=0
  else
    install -D -m "$mode" "$tmp" "$path"
    rm -f "$tmp"
    echo "wrote $path"
    changed=1
    writes=$((writes + 1))
  fi
}

# set_ini_key FILE KEY VALUE: set KEY=VALUE in a flat ini file (one section).
set_ini_key() {
  local file=$1 key=$2 value=$3
  changed=0
  if grep -q "^${key}=${value}\$" "$file"; then
    return 0
  elif grep -q "^${key}=" "$file"; then
    sed -i "s|^${key}=.*|${key}=${value}|" "$file"
  else
    printf '%s=%s\n' "$key" "$value" >>"$file"
  fi
  echo "set $key=$value in $file"
  changed=1
  writes=$((writes + 1))
}

# --- Time -------------------------------------------------------------------
log "time zone and NTP"
[ "$(timedatectl show -p Timezone --value)" = "$timezone" ] || timedatectl set-timezone "$timezone"
timedatectl set-ntp true
for _ in $(seq 1 60); do
  [ "$(timedatectl show -p NTPSynchronized --value)" = yes ] && break
  sleep 5
done
[ "$(timedatectl show -p NTPSynchronized --value)" = yes ] || die "clock not NTP-synchronized after 5 min"
date

# --- Packages (apt timers paused meanwhile) -----------------------------------
log "pausing apt timers and unattended-upgrades"
# Re-enabled on every exit, also when a later step fails.
trap 'systemctl enable --now "${apt_timers[@]}" >/dev/null 2>&1 || true' EXIT
systemctl stop "${apt_timers[@]}"
# A job the timers already started keeps running: wait up to 10 min for it to
# finish, so it cannot start its next apt step between ours.
for _ in $(seq 1 120); do
  systemctl is-active --quiet apt-daily.service apt-daily-upgrade.service || break
  sleep 5
done
apt_opts=(-o DPkg::Lock::Timeout=600 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
export DEBIAN_FRONTEND=noninteractive

log "apt update, full-upgrade, packages"
apt-get "${apt_opts[@]}" update
apt-get "${apt_opts[@]}" -y full-upgrade
apt-get "${apt_opts[@]}" -y install "${packages[@]}"

# --- age (release binary) -------------------------------------------------------
log "age $AGE_VERSION from the GitHub release"
# Remove Ubuntu's age so no older /usr/bin/age can be picked up instead.
age_status="$(dpkg-query -W -f='${db:Status-Abbrev}' age 2>/dev/null || true)"
if grep -q '^.i' <<<"$age_status"; then
  apt-get "${apt_opts[@]}" -y purge age
  echo "purged apt package age"
  writes=$((writes + 1))
fi
age_have="$(/usr/local/bin/age --version 2>/dev/null || true)"
if [ "$age_have" != "$AGE_VERSION" ] || [ ! -x /usr/local/bin/age-keygen ]; then
  # Subshell: its own EXIT trap removes the temp dir; die fails the whole run.
  (
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    tarball="age-$AGE_VERSION-linux-amd64.tar.gz"
    curl -fsSL -o "$tmp/$tarball" \
      "https://github.com/FiloSottile/age/releases/download/$AGE_VERSION/$tarball"
    echo "$AGE_SHA256_AMD64  $tmp/$tarball" | sha256sum -c --quiet - \
      || die "$tarball: SHA-256 mismatch (expected $AGE_SHA256_AMD64); update AGE_SHA256_AMD64 together with AGE_VERSION"
    tar -xzf "$tmp/$tarball" -C "$tmp" age/age age/age-keygen
    install -m 0755 "$tmp/age/age" "$tmp/age/age-keygen" /usr/local/bin/
  )
  echo "installed age $AGE_VERSION (was: ${age_have:-none}) to /usr/local/bin"
  writes=$((writes + 1))
fi
[ "$(/usr/local/bin/age --version)" = "$AGE_VERSION" ] || die "/usr/local/bin/age is not $AGE_VERSION"
[ "$(command -v age)" = /usr/local/bin/age ] || die "age resolves to $(command -v age), not /usr/local/bin/age"

# --- Admin user and SSH ---------------------------------------------------------
log "admin SSH key and sshd hardening"
home="$(getent passwd "$admin_user" | cut -d: -f6)"
[ -n "$home" ] || die "user $admin_user does not exist"
install -d -m 0700 -o "$admin_user" -g "$admin_user" "$home/.ssh"
touch "$home/.ssh/authorized_keys"
grep -qF "$admin_key" "$home/.ssh/authorized_keys" || echo "$admin_key" >>"$home/.ssh/authorized_keys"
chown "$admin_user:$admin_user" "$home/.ssh/authorized_keys"
chmod 0600 "$home/.ssh/authorized_keys"
# Key-only SSH. Only after the key is in place, so this cannot lock us out.
# sshd takes the *first* value of a keyword, so the drop-in must sort before
# the installer's 50-cloud-init.conf (PasswordAuthentication yes when password
# SSH was ticked in the installer): 00-, not 90-.
sshd_old=/etc/ssh/sshd_config.d/90-k3s-ste-1.conf
put /etc/ssh/sshd_config.d/00-k3s-ste-1.conf 0644 <<'EOF'
# k3s-ste-1 (bootstrap-host.sh): key-only SSH, no root login. 00- so it wins
# over later drop-ins (sshd uses the first value it reads).
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
EOF
if [ -f "$sshd_old" ]; then
  rm -f "$sshd_old"
  echo "removed $sshd_old"
  changed=1
  writes=$((writes + 1))
fi
if [ "$changed" -eq 1 ]; then
  sshd -t || die "sshd config invalid"
  systemctl try-reload-or-restart ssh.service
fi
# Capture first: `cmd | grep -q` under pipefail can fail on SIGPIPE.
sshd_eff="$(sshd -T)"
grep -qx 'passwordauthentication no' <<<"$sshd_eff" || die "sshd still allows passwords: check /etc/ssh/sshd_config.d/"
grep -qx 'permitrootlogin no' <<<"$sshd_eff" || die "sshd still allows root login: check /etc/ssh/sshd_config.d/"

# --- Host name ----------------------------------------------------------------
log "host name"
[ "$(hostnamectl hostname)" = "$short" ] || hostnamectl hostname "$short"
# `hostname -f` must print the FQDN (runbook P3.2).
if grep -q '^127\.0\.1\.1[[:space:]]' /etc/hosts; then
  grep -q "^127\.0\.1\.1[[:space:]]\+$fqdn $short\$" /etc/hosts \
    || sed -i "s/^127\.0\.1\.1[[:space:]].*/127.0.1.1 $fqdn $short/" /etc/hosts
else
  echo "127.0.1.1 $fqdn $short" >>/etc/hosts
fi

# --- Kernel, journald, networkd -------------------------------------------------
log "sysctl, journald, networkd"
# Kubernetes needs more inotify watches than the Ubuntu default.
put /etc/sysctl.d/90-k3s.conf 0644 <<'EOF'
fs.inotify.max_user_instances = 1024
fs.inotify.max_user_watches = 524288
EOF
[ "$changed" -eq 0 ] || sysctl --system >/dev/null

put /etc/systemd/journald.conf.d/90-size.conf 0644 <<'EOF'
[Journal]
SystemMaxUse=500M
EOF
[ "$changed" -eq 0 ] || systemctl restart systemd-journald

# Leave Cilium's routes and ip rules alone. Without this, a systemd-networkd
# restart (e.g. during unattended upgrades) deletes them and pod networking
# breaks until the Cilium agent restarts. Takes effect at the next reboot or
# networkd restart (none needed now: k3s is not installed yet).
put /etc/systemd/networkd.conf.d/90-cilium.conf 0644 <<'EOF'
[Network]
ManageForeignRoutingPolicyRules=no
ManageForeignRoutes=no
EOF

# --- Laptop as a server: lid, sleep -------------------------------------------
log "lid switch ignored, sleep targets masked"
put /etc/systemd/logind.conf.d/90-lid.conf 0644 <<'EOF'
[Login]
HandleLidSwitch=ignore
HandleLidSwitchExternalPower=ignore
HandleLidSwitchDocked=ignore
EOF
# logind can be restarted safely on current systemd; sessions survive.
[ "$changed" -eq 0 ] || systemctl restart systemd-logind
systemctl mask sleep.target suspend.target hibernate.target hybrid-sleep.target \
  suspend-then-hibernate.target >/dev/null

# --- Fans ---------------------------------------------------------------------
log "fan control (mbpfan, applesmc, coretemp)"
put /etc/modules-load.d/mbpfan.conf 0644 <<'EOF'
applesmc
coretemp
EOF
modprobe applesmc || die "applesmc does not load (needed by mbpfan)"
modprobe coretemp || die "coretemp does not load (needed by mbpfan)"
mods="$(lsmod)"
grep -qw applesmc <<<"$mods" || die "applesmc not loaded"
grep -qw coretemp <<<"$mods" || die "coretemp not loaded"
systemctl enable --now mbpfan.service >/dev/null
systemctl is-active --quiet mbpfan.service || die "mbpfan is not running"

# --- Battery as a mini UPS ----------------------------------------------------
# On AC loss the battery keeps the node running; at the action level upowerd
# powers off cleanly. AutoBoot=%03 in NVRAM (set on macOS, runbook P0.9)
# boots it again when AC returns.
log "upower: power off on critical battery"
conf=/etc/UPower/UPower.conf
[ -f "$conf" ] || die "$conf missing (upower not installed?)"
changed_any=0
# Old battery: act early, percentages are less trustworthy near empty.
for kv in UsePercentageForPolicy=true PercentageLow=25 PercentageCritical=15 \
  PercentageAction=10 CriticalPowerAction=PowerOff; do
  set_ini_key "$conf" "${kv%%=*}" "${kv#*=}"
  changed_any=$((changed_any | changed))
done
# upower.service is only D-Bus activated on a server (no desktop asks for
# it), so pull it in at boot explicitly; otherwise nobody watches the battery.
systemctl add-wants multi-user.target upower.service >/dev/null
if [ "$changed_any" -eq 1 ]; then
  systemctl restart upower.service
else
  systemctl start upower.service
fi
systemctl is-active --quiet upower.service || die "upower is not running"

# --- Swap off -----------------------------------------------------------------
log "swap off permanently"
swapoff -a
# Comment out swap entries (already commented lines start with # and are skipped).
sed -i -E '/^[^#].*[[:space:]]swap[[:space:]]/s/^/#/' /etc/fstab
rm -f /swap.img /swapfile
[ -z "$(swapon --noheadings)" ] || die "swap still active: $(swapon --noheadings)"

# --- Wi-Fi off ----------------------------------------------------------------
# The server uses Ethernet only. BCM43602 uses brcmfmac.
log "Wi-Fi disabled"
put /etc/modprobe.d/90-k3s-ste-1-no-wifi.conf 0644 <<'EOF'
# k3s-ste-1 (bootstrap-host.sh): Ethernet only, no Wi-Fi.
blacklist brcmfmac
blacklist brcmutil
install brcmfmac /bin/false
EOF
[ "$changed" -eq 0 ] || update-initramfs -u
# Unload now (the blacklist covers the next boot). brcmfmac_wcc/_bca/_cyw are
# vendor modules that hold brcmfmac, so they go first.
for m in brcmfmac_wcc brcmfmac_bca brcmfmac_cyw brcmfmac brcmutil; do
  mods="$(lsmod)"
  if grep -q "^$m " <<<"$mods"; then modprobe -r "$m" || true; fi
done
if command -v rfkill >/dev/null; then rfkill block wlan || true; fi

# --- Network watchdog ---------------------------------------------------------
# The USB dock can lose lan0 for good (Alpine Ridge does not re-enumerate USB 3
# after a dock power loss, runbook P0.14). Only a reboot brings it back, so
# reboot when lan0 stays unhealthy for 5 min, with boot-loop guards (3/h,
# 6/24 h, fail closed) and escalation to a forced reboot if it hangs.
log "lan0 watchdog (script, service, timer)"
put /usr/local/sbin/lan0-watchdog.sh 0755 <<'EOF_WD'
#!/usr/bin/env bash
# lan0 watchdog (bootstrap-host.sh). Run by lan0-watchdog.timer every 30 s.
# Unhealthy = interface missing, operstate not up, or no IPv4 address.
# Reboots after THRESHOLD s unhealthy, never within BOOT_GRACE s of boot, at
# most 3 times per hour and 6 times per 24 h. Fails closed: when its state
# cannot be written or read it only logs. A requested reboot that has not
# happened ESCALATE_AFTER s later (seen on a later timer run) is escalated to
# `systemctl reboot --force`, then `--force --force`.
# Output goes to stdout only (the journal captures it under the unit).
# Env overrides (for dry runs): IFACE, DRYRUN=1, THRESHOLD, BOOT_GRACE,
# ESCALATE_AFTER, SINCE_FILE, REBOOTS_FILE, UPTIME_FILE, CAPPED_FILE,
# REQUESTED_FILE.
set -u
iface=${IFACE:-lan0}
threshold=${THRESHOLD:-300}           # s unhealthy before a reboot
boot_grace=${BOOT_GRACE:-600}         # no reboot this soon after boot
escalate_after=${ESCALATE_AFTER:-300} # s before a requested reboot is forced
max_hour=3
max_day=6
since_file=${SINCE_FILE:-/run/lan0-watchdog.since}
reboots_file=${REBOOTS_FILE:-/var/lib/lan0-watchdog/reboots}
uptime_file=${UPTIME_FILE:-/proc/uptime}
# /run is empty after every boot, so these reset with a successful reboot.
capped_file=${CAPPED_FILE:-/run/lan0-watchdog.capped}          # last "capped" log
requested_file=${REQUESTED_FILE:-/run/lan0-watchdog.requested} # "<epoch> <level>"

say() { echo "$*"; }
is_num() { case ${1:-} in '' | *[!0-9]*) return 1 ;; esac; }

healthy() {
  local addrs
  [ -e "/sys/class/net/$iface" ] || return 1
  [ "$(cat "/sys/class/net/$iface/operstate" 2>/dev/null)" = up ] || return 1
  addrs=$(ip -4 -o addr show dev "$iface" 2>/dev/null)
  grep -q inet <<<"$addrs"
}

if healthy; then
  rm -f "$since_file" "$requested_file"
  exit 0
fi

now=$(date +%s)

# A reboot was requested earlier and the host is still up: escalate.
# Note: once shutdown really starts this timer is stopped; a hung shutdown is
# ended by reboot.target's own JobTimeoutSec (30 min, reboot-force).
if [ -s "$requested_file" ]; then
  read -r req_at level <"$requested_file"
  if ! is_num "$req_at" || ! is_num "${level:-}"; then
    req_at=0 level=0
  fi
  if [ $((now - req_at)) -lt "$escalate_after" ]; then
    exit 0
  fi
  if [ "$level" -eq 0 ]; then
    next=1 args=(--force)
  else
    next=2 args=(--force --force)
  fi
  if [ "${DRYRUN:-0}" = 1 ]; then
    say "DRYRUN: would run systemctl reboot ${args[*]}: reboot requested $((now - req_at))s ago, host still up"
    exit 0
  fi
  echo "$now $next" >"$requested_file" 2>/dev/null || true
  say "reboot requested $((now - req_at))s ago, host still up: systemctl reboot ${args[*]}"
  systemctl reboot "${args[@]}"
  exit 0
fi

[ -s "$since_file" ] || echo "$now" >"$since_file"
since=$(cat "$since_file" 2>/dev/null)
is_num "$since" || { since=$now; echo "$now" >"$since_file"; }
down=$((now - since))
up=$(cut -d. -f1 "$uptime_file" 2>/dev/null)
is_num "$up" || up=0

if [ "$down" -lt "$threshold" ]; then
  exit 0
fi
if [ "$up" -lt "$boot_grace" ]; then
  say "$iface unhealthy for ${down}s but uptime ${up}s < ${boot_grace}s: not rebooting"
  exit 0
fi

# Reboot history: fail closed if it cannot be kept.
mkdir -p "$(dirname "$reboots_file")" 2>/dev/null
touch "$reboots_file" 2>/dev/null
if [ ! -w "$reboots_file" ]; then
  say "$iface unhealthy for ${down}s, but state $reboots_file not writable: not rebooting"
  exit 0
fi
# Keep the last 24 h only.
if ! awk -v c="$((now - 86400))" '$1 ~ /^[0-9]+$/ && $1 > c' "$reboots_file" >"$reboots_file.tmp" 2>/dev/null \
  || ! mv "$reboots_file.tmp" "$reboots_file" 2>/dev/null; then
  rm -f "$reboots_file.tmp" 2>/dev/null
  say "$iface unhealthy for ${down}s, but state $reboots_file not writable: not rebooting"
  exit 0
fi
hour=$(awk -v c="$((now - 3600))" '$1 > c' "$reboots_file" 2>/dev/null | wc -l | tr -d ' ')
day=$(wc -l <"$reboots_file" 2>/dev/null | tr -d ' ')
if ! is_num "$hour" || ! is_num "$day"; then
  say "$iface unhealthy for ${down}s, but state $reboots_file unreadable: not rebooting"
  exit 0
fi

if [ "$hour" -ge "$max_hour" ] || [ "$day" -ge "$max_day" ]; then
  # Log the capped state once per hour, not every 30 s.
  last=$(cat "$capped_file" 2>/dev/null)
  is_num "$last" || last=0
  if [ $((now - last)) -ge 3600 ]; then
    say "$iface unhealthy for ${down}s, but $hour watchdog reboots in the last hour (max $max_hour) and $day in 24 h (max $max_day): not rebooting"
    echo "$now" >"$capped_file" 2>/dev/null || true
  fi
  exit 0
fi

if [ "${DRYRUN:-0}" = 1 ]; then
  say "DRYRUN: would reboot: $iface unhealthy for ${down}s (reboots: $hour in the last hour, $day in 24 h)"
  exit 0
fi
echo "$now" >>"$reboots_file"
echo "$now 0" >"$requested_file" 2>/dev/null || true
say "$iface unhealthy for ${down}s: rebooting (reboot $((hour + 1)) of $max_hour per hour, $((day + 1)) of $max_day per 24 h)"
systemctl reboot
EOF_WD
wd_changed=$changed
put /etc/systemd/system/lan0-watchdog.service 0644 <<'EOF'
[Unit]
Description=Reboot when lan0 stays down (bootstrap-host.sh)

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/lan0-watchdog.sh
EOF
wd_changed=$((wd_changed | changed))
put /etc/systemd/system/lan0-watchdog.timer 0644 <<'EOF'
[Unit]
Description=Check lan0 every 30 s (bootstrap-host.sh)

[Timer]
OnBootSec=2min
OnUnitActiveSec=30s
AccuracySec=1s

[Install]
WantedBy=timers.target
EOF
timer_changed=$changed
wd_changed=$((wd_changed | changed))
[ "$wd_changed" -eq 0 ] || systemctl daemon-reload
# A running timer keeps its old schedule until it is restarted.
if [ "$timer_changed" -eq 1 ] && systemctl is-active --quiet lan0-watchdog.timer; then
  systemctl restart lan0-watchdog.timer
fi
if ! systemctl is-enabled --quiet lan0-watchdog.timer; then
  writes=$((writes + 1))
  echo "enabled lan0-watchdog.timer"
fi
systemctl enable --now lan0-watchdog.timer >/dev/null
systemctl is-active --quiet lan0-watchdog.timer || die "lan0-watchdog.timer is not active"

# ModemManager claimed lan0 as a modem port (journal): remove it. Only
# libmm-glib0 depends on it (a library, stays installed).
log "ModemManager removed and masked"
mm_status="$(dpkg-query -W -f='${db:Status-Abbrev}' modemmanager 2>/dev/null || true)"
if grep -q '^.i' <<<"$mm_status"; then
  apt-get "${apt_opts[@]}" -y purge modemmanager
  echo "purged modemmanager"
  writes=$((writes + 1))
fi
if [ "$(systemctl is-enabled ModemManager.service 2>/dev/null || true)" != masked ]; then
  systemctl stop ModemManager.service 2>/dev/null || true
  systemctl disable ModemManager.service 2>/dev/null || true
  systemctl mask ModemManager.service >/dev/null
  echo "masked ModemManager.service"
  writes=$((writes + 1))
fi

# --- apt timers back on -------------------------------------------------------
log "re-enabling apt timers"
systemctl enable --now "${apt_timers[@]}"
trap - EXIT

# --- Summary ------------------------------------------------------------------
log "summary"
echo "os:       ${PRETTY_NAME:-?}, kernel $(uname -r)"
echo "host:     $(hostname -f)"
echo "swap:     $(swapon --noheadings | wc -l) active"
mods="$(lsmod)"
echo "wifi:     $(grep -c '^brcm' <<<"$mods" || true) brcm* modules loaded"
echo "mbpfan:   $(systemctl is-active mbpfan.service)"
echo "upower:   $(systemctl is-active upower.service), $(grep -E '^CriticalPowerAction=' "$conf")"
echo "age:      $(age --version) at $(command -v age)"
echo "watchdog: $(systemctl is-active lan0-watchdog.timer), ModemManager $(systemctl is-enabled ModemManager.service 2>/dev/null || true)"
echo "changes:  $writes config files or packages changed (0 on a repeat run)"
echo "timers:   $(systemctl is-active "${apt_timers[@]}" | tr '\n' ' ')"
if [ -f /run/reboot-required ]; then
  echo "reboot required (new kernel or libraries)"
fi
echo "bootstrap done"
