#!/usr/bin/env bash
#
# Read-only diagnostic for `Radio > LoRa mesh` (`urf mesh`).
#
# `urf mesh` has one failure mode that looks like several: "Nothing to talk to"
# is printed whenever it cannot see a Meshtastic node at all, and that can mean
# a stale copy of `urf`, a missing meshtasticd, or a meshtasticd that is
# installed somewhere the check does not look. This script prints every fact
# that decision is made from, in order, and then says which of them is wrong.
#
# It changes nothing: no sudo, no writes outside a temp report, no service
# restarts. Run it as your normal user:
#
#     ./tools/diag-mesh.sh
#
# The report is printed and also saved to ${TMPDIR:-/tmp}/phalanx-mesh-diag.txt,
# so it can be scp'd off the device instead of retyped.
#
set -u

REPORT="${TMPDIR:-/tmp}/phalanx-mesh-diag.txt"
exec > >(tee "$REPORT") 2>&1

have() { command -v "$1" >/dev/null 2>&1; }
sec()  { printf '\n=== %s ===\n' "$*"; }
# A probe that could hang (a service query, a TCP connect) gets a ceiling.
tmo() {
    local s="$1"; shift
    if have timeout; then timeout "$s" "$@"; else "$@"; fi
}

printf 'Phalanx OS - mesh diagnostic\n'
printf 'run: %s\n' "$(date)"
printf 'as:  %s@%s\n' "${USER:-?}" "$(hostname 2>/dev/null || echo '?')"
printf 'This is read-only. Nothing is installed, started or changed.\n'

# Flags the verdict at the end is built from.
urf_fix=0; tt=0; md_bin=0; md_cfg=0; md_unit=0; md_profile=0; ctl=0; port=0; saved=0; onboard=1

# --------------------------------------------------------------------------
sec "1. system"
uname -srm 2>/dev/null || uname -a
if [ -r /etc/os-release ]; then . /etc/os-release; printf 'os:  %s\n' "${PRETTY_NAME:-?}"; fi
if [ -r /proc/device-tree/model ]; then
    printf 'board: %s\n' "$(tr -d '\0' </proc/device-tree/model)"
fi
printf 'PATH: %s\n' "$PATH"
printf 'groups: %s\n' "$(id -nG 2>/dev/null)"

# --------------------------------------------------------------------------
sec "2. urf - which copy runs, and does it have the meshtasticd fix"
# More than one copy on PATH is how a fix "does not work": the shell keeps
# finding an older urf in /usr/local/bin while the repo symlink is correct.
if have urf; then
    while IFS= read -r p; do
        [ -n "$p" ] || continue
        real="$(readlink -f "$p" 2>/dev/null || printf '%s' "$p")"
        if grep -q '^mesh_daemon_present()' "$real" 2>/dev/null; then
            fix=yes; urf_fix=1
        else
            fix=NO
        fi
        printf '  %s -> %s  [sbin fix: %s]\n' "$p" "$real" "$fix"
    done < <(type -ap urf 2>/dev/null)
else
    printf '  urf: NOT FOUND on PATH\n'
fi

URF_REAL="$(readlink -f "$(command -v urf 2>/dev/null)" 2>/dev/null || command -v urf 2>/dev/null || true)"
REPO=""
if [ -n "$URF_REAL" ]; then
    REPO="$(git -C "$(dirname "$URF_REAL")" rev-parse --show-toplevel 2>/dev/null || true)"
fi
if [ -n "$REPO" ]; then
    printf '\ncheckout: %s\n' "$REPO"
    printf 'commit:   %s\n' "$(git -C "$REPO" log -1 --oneline 2>/dev/null || echo '?')"
    printf 'dirty:    %s\n' "$(git -C "$REPO" status --porcelain 2>/dev/null | wc -l) file(s)"
    if [ -r "$REPO/install.sh" ]; then
        stage="$(awk '/^stage_[a-z_]+\(\)/ { s=$1 } /termtastic - the default Meshtastic client/ { print s; exit }' "$REPO/install.sh")"
        printf 'install.sh termtastic block: %s\n' "${stage:-NOT FOUND}"
        printf 'install.sh TERMTASTIC_VERSION: %s\n' \
            "$(grep -c '^TERMTASTIC_VERSION=' "$REPO/install.sh")"
    fi
else
    printf '\ncheckout: not a git checkout (or urf missing) - cannot tell how old this copy is\n'
fi

# --------------------------------------------------------------------------
sec "3. termtastic"
if have termtastic; then
    tt=1
    printf 'binary: %s\n' "$(command -v termtastic)"
else
    printf 'binary: NOT FOUND\n'
fi
ls -l /usr/local/bin/termtastic 2>&1
printf 'version marker: %s\n' "$(cat /opt/termtastic/.phalanx-version 2>/dev/null || echo 'missing')"

# --------------------------------------------------------------------------
sec "4. meshtasticd - is it installed?"
# Same set of places urf's mesh_daemon_present checks. Debian does not put
# /usr/sbin on a normal user's PATH, and the HackerGadgets unit runs the
# daemon from /usr/sbin/meshtasticd - so `command -v` alone is not the answer.
if have meshtasticd; then md_bin=1; fi
for p in /usr/sbin/meshtasticd /usr/bin/meshtasticd /usr/local/bin/meshtasticd; do
    if [ -x "$p" ]; then md_bin=1; fi
    ls -l "$p" 2>&1
done
[ -d /etc/meshtasticd ] && md_cfg=1
if have systemctl && systemctl cat meshtasticd.service >/dev/null 2>&1; then md_unit=1; fi
printf 'present by urf rules: %s\n' \
    "$([ "$md_bin$md_cfg$md_unit" != 000 ] && echo yes || echo NO)"
if have dpkg-query; then
    dpkg-query -W -f='dpkg: ${Package} ${Version} ${Status}\n' meshtasticd 2>&1
fi
if have meshtastic; then
    printf 'meshtastic CLI: %s\n' "$(command -v meshtastic)"
else
    printf 'meshtastic CLI: not installed (needed once to set lora.region)\n'
fi

# --------------------------------------------------------------------------
sec "5. meshtasticd - service"
if have systemctl; then
    printf 'enabled: %s\n' "$(systemctl is-enabled meshtasticd 2>&1)"
    printf 'active:  %s\n' "$(systemctl is-active meshtasticd 2>&1)"
    printf '\nunit:\n'
    systemctl cat meshtasticd.service 2>&1 | grep -E '^(#|ExecStart|User|Group|Restart)' | head -12
    printf '\nstatus:\n'
    systemctl status meshtasticd --no-pager -l 2>&1 | head -15
    printf '\nrecent journal:\n'
    journalctl -u meshtasticd -n 30 --no-pager 2>&1 | tail -30
else
    printf 'systemctl: not available\n'
fi
printf '\nprocess:\n'
ps -eo pid,args 2>/dev/null | grep '[m]eshtasticd' || echo '  none'

# --------------------------------------------------------------------------
sec "6. meshtasticd - config"
ls -la /etc/meshtasticd 2>&1
printf '\nconfig.d / available.d:\n'
ls -la /etc/meshtasticd/config.d /etc/meshtasticd/available.d 2>&1
if [ -r /etc/meshtasticd/config.d/aio-v2-lora.yaml ]; then
    md_profile=1
    printf '\nAIO v2 LoRa profile: present\n'
else
    printf '\nAIO v2 LoRa profile: MISSING (./install.sh aio installs it)\n'
fi
printf '\nactive config (comments stripped):\n'
if [ -r /etc/meshtasticd/config.yaml ]; then
    grep -vE '^[[:space:]]*(#|$)' /etc/meshtasticd/config.yaml | head -30
else
    printf '  /etc/meshtasticd/config.yaml: missing or unreadable\n'
fi

# --------------------------------------------------------------------------
sec "7. TCP 4403 - the port urf waits for"
if tmo 3 bash -c 'exec 3<>/dev/tcp/127.0.0.1/4403' 2>/dev/null; then
    port=1
    printf '127.0.0.1:4403: OPEN\n'
else
    printf '127.0.0.1:4403: closed (normal while the LoRa rail is off)\n'
fi
if have ss; then
    ss -ltn 2>/dev/null | grep -E '(:4403|Local)' || true
fi

# --------------------------------------------------------------------------
sec "8. AIO v2 board and rail control"
printf 'SPI1 (SX1262 bus): '
if [ -e /dev/spidev1.0 ]; then echo 'present'; else echo 'MISSING - overlay not active (reboot?)'; fi
printf 'sudo -n for meshtasticd (aiov2_ctl uses it to start the daemon): '
if ! have sudo; then
    echo 'sudo not available'
else
    probe="$(sudo -n systemctl is-enabled --quiet meshtasticd 2>&1)"
    case "$probe" in
        *"password is required"* | *"not allowed"* | *"a terminal is required"*)
            echo 'DENIED - ./install.sh aio installs the scoped NOPASSWD rule' ;;
        *)
            echo 'allowed' ;;
    esac
fi
if have aiov2_ctl; then
    ctl=1
    printf 'aiov2_ctl: %s\n' "$(command -v aiov2_ctl)"
    printf '\nrails:\n'
    tmo 5 aiov2_ctl 2>&1 | head -10
    printf '\nstatus:\n'
    tmo 5 aiov2_ctl --status 2>&1 | head -15
else
    printf 'aiov2_ctl: NOT FOUND\n'
fi
if have pinctrl; then
    printf '\nLORA GPIO16:\n'
    tmo 3 pinctrl get 16 2>&1
else
    printf 'pinctrl: NOT FOUND (apt install raspi-utils)\n'
fi
printf '\nconfig.txt include:\n'
grep -n 'phalanx-aio' /boot/firmware/config.txt 2>&1 || echo '  no include line'
ls -l /boot/firmware/phalanx-aio.txt 2>&1

# --------------------------------------------------------------------------
sec "9. serial nodes"
ls -l /dev/serial/by-id 2>&1
ls -l /dev/ttyACM* /dev/ttyUSB* 2>&1

# --------------------------------------------------------------------------
sec "10. saved choice and termtastic config"
MESH_CONF="${XDG_CONFIG_HOME:-$HOME/.config}/phalanx/mesh.conf"
if [ -r "$MESH_CONF" ]; then
    saved=1
    printf '%s:\n' "$MESH_CONF"
    grep -vE '^[[:space:]]*(#|$)' "$MESH_CONF" 2>&1
    saved_args="$(sed -n 's/^MESH_ARGS="\(.*\)"$/\1/p' "$MESH_CONF" | tail -1)"
    case "$saved_args" in
        -s\ *)
            onboard=0
            dev="${saved_args#-s }"; dev="${dev%% *}"
            if [ -e "$dev" ]; then
                printf 'saved serial node: %s (present)\n' "$dev"
            else
                printf 'saved serial node: %s (GONE - urf mesh-target to repick)\n' "$dev"
            fi
            ;;
        -i\ *) printf 'saved TCP node: %s\n' "${saved_args#-i }" ;;
    esac
else
    printf '%s: missing (urf mesh will ask once)\n' "$MESH_CONF"
fi
printf '\ntermtastic app.ron:\n'
grep -n 'active_device' "$HOME/.config/termtastic/app.ron" 2>&1 | head -3

# --------------------------------------------------------------------------
sec "11. apt - where would meshtasticd come from"
if have apt-cache; then
    apt-cache policy meshtasticd 2>&1 | head -8
fi
grep -rns 'hackergadgets\|meshtastic' /etc/apt/sources.list /etc/apt/sources.list.d/ 2>/dev/null | head -8 || true

# --------------------------------------------------------------------------
sec "verdict"
if [ "$urf_fix" = 0 ]; then
    printf '* urf on PATH does NOT have the meshtasticd fix.\n'
    printf '  The device is running an old copy. In the checkout above:\n'
    printf '    git pull && ./install.sh dotfiles\n'
    printf '  (dotfiles are symlinked, so the pull alone usually updates urf too.)\n'
elif [ "$tt" = 0 ]; then
    printf '* termtastic is not installed. Run ./install.sh - the tools stage\n'
    printf '  installs it on every machine, board or not.\n'
elif [ "$md_bin$md_cfg$md_unit" = 000 ]; then
    printf '* meshtasticd is NOT installed anywhere urf looks. That is the\n'
    printf '  "Nothing to talk to" branch. `./install.sh aio` installs it,\n'
    printf '  adds the AIO v2 pin map and keeps it off at boot.\n'
elif [ "$onboard" = 1 ] && [ ! -e /dev/spidev1.0 ]; then
    printf '* /dev/spidev1.0 is missing - the SX1262 SPI1 bus does not exist.\n'
    printf '  `./install.sh aio` adds dtoverlay=spi1-1cs to config.txt; it\n'
    printf '  only takes effect after a reboot.\n'
elif [ "$onboard" = 1 ] && [ "$md_profile" = 0 ]; then
    printf '* meshtasticd has no AIO v2 radio profile, so it finds no sx1262\n'
    printf '  and exits. `./install.sh aio` installs\n'
    printf '  /etc/meshtasticd/config.d/aio-v2-lora.yaml.\n'
elif [ "$port" = 0 ]; then
    printf '* meshtasticd is installed but nothing answers on 4403 right now.\n'
    printf '  If you ran this without `urf mesh`, that is expected (rail off).\n'
    printf '  If `urf mesh` fails, the rail came up but the daemon did not:\n'
    printf '    journalctl -u meshtasticd -n 50 --no-pager\n'
    printf '    sudo systemctl status meshtasticd --no-pager\n'
elif [ "$saved" = 0 ]; then
    printf '* No saved node yet - `urf mesh` will ask once, then remember it.\n'
    printf '  Everything it needs is present on this machine.\n'
else
    printf '* Every piece urf checks for is present. If `urf mesh` still\n'
    printf '  refuses, the report above has the mismatch - send it along.\n'
fi

printf '\nreport saved to %s\n' "$REPORT" >&2
