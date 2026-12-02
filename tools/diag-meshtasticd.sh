#!/usr/bin/env bash
#
# Read-only diagnostic for the meshtasticd side of `Radio > LoRa mesh`.
#
# `urf mesh` powers the LoRa rail and then waits 10 s for 127.0.0.1:4403.
# When that times out, the cause is almost always one of:
#
#   1. no /dev/spidev1.0        - the SPI1 overlay is not active (needs reboot)
#   2. no AIO v2 radio profile  - meshtasticd finds no sx1262 and exits
#   3. sudo -n needs a password - aiov2_ctl cannot start the service
#   4. start-limit-hit          - systemd gave up after a crash loop
#
# This prints those in that order, plus the daemon's own log, and then says
# which one it is. It changes nothing: no sudo password is asked for, no
# service is started or stopped. Run it right after `urf mesh` fails.
#
#     ./tools/diag-meshtasticd.sh
#
# The report is printed and also saved to
# ${TMPDIR:-/tmp}/phalanx-meshtasticd-diag.txt, so it can be scp'd off the
# device instead of retyped.
#
set -u

REPORT="${TMPDIR:-/tmp}/phalanx-meshtasticd-diag.txt"
exec > >(tee "$REPORT") 2>&1

have() { command -v "$1" >/dev/null 2>&1; }
sec()  { printf '\n=== %s ===\n' "$*"; }
tmo() {
    local s="$1"; shift
    if have timeout; then timeout "$s" "$@"; else "$@"; fi
}

printf 'Phalanx OS - meshtasticd diagnostic\n'
printf 'run: %s\n' "$(date)"
printf 'as:  %s@%s\n' "${USER:-?}" "$(hostname 2>/dev/null || echo '?')"
printf 'This is read-only. Nothing is installed, started or changed.\n'

# Flags the verdict is built from.
spi=0; profile=0; sudo_ok=0; port=0; limit=0; noradio=0

# --------------------------------------------------------------------------
sec "1. SPI1 - the bus the SX1262 sits on"
if [ -e /dev/spidev1.0 ]; then
    spi=1
    ls -l /dev/spidev1.0
else
    printf '/dev/spidev1.0: MISSING\n'
    printf 'dtoverlay=spi1-1cs is not active. It is added by ./install.sh aio\n'
    printf 'and only takes effect after a reboot.\n'
fi
if [ -r /proc/device-tree/model ]; then
    printf 'board: %s\n' "$(tr -d '\0' </proc/device-tree/model)"
fi

# --------------------------------------------------------------------------
sec "2. AIO v2 radio profile"
PROFILE=/etc/meshtasticd/config.d/aio-v2-lora.yaml
if [ -r "$PROFILE" ]; then
    profile=1
    printf '%s: present\n\n' "$PROFILE"
    grep -vE '^[[:space:]]*(#|$)' "$PROFILE"
else
    printf '%s: MISSING\n' "$PROFILE"
    printf 'Without it meshtasticd starts, finds no sx1262 and exits.\n'
    printf './install.sh aio installs it.\n'
fi
printf '\nother config.d fragments:\n'
ls -la /etc/meshtasticd/config.d 2>&1

# --------------------------------------------------------------------------
sec "3. service state"
if have systemctl; then
    printf 'enabled: %s\n' "$(systemctl is-enabled meshtasticd 2>&1 || true)"
    printf 'active:  %s\n' "$(systemctl is-active meshtasticd 2>&1 || true)"
    printf '\nunit:\n'
    systemctl cat meshtasticd.service 2>&1 | grep -E '^(#|ExecStart|User|Group|Restart)' | head -12
    printf '\nstatus:\n'
    systemctl status meshtasticd --no-pager -l 2>&1 | head -18
else
    printf 'systemctl: not available\n'
fi

# --------------------------------------------------------------------------
sec "4. can aiov2_ctl start it without a password?"
# aiov2_ctl does `sudo -n systemctl start meshtasticd`; -n never prompts, so on
# a machine where sudo wants a password the start fails silently and the port
# simply never opens. Probe the exact command the sudoers rule covers, not
# `sudo -n true` - the rule is deliberately scoped to this one unit, so a
# general probe would still fail after the rule is installed.
if have sudo; then
    probe="$(sudo -n systemctl is-enabled --quiet meshtasticd 2>&1)"
    case "$probe" in
        *"password is required"* | *"not allowed"* | *"a terminal is required"*)
            printf 'sudo -n systemctl ... meshtasticd: DENIED\n'
            printf 'aiov2_ctl cannot start the daemon. ./install.sh aio installs a\n'
            printf 'NOPASSWD rule scoped to this unit. Until then, start it by hand\n'
            printf 'to see the real error:\n'
            printf '  aiov2_ctl LORA on\n'
            printf '  sudo systemctl start meshtasticd\n'
            ;;
        *)
            sudo_ok=1
            printf 'sudo -n systemctl ... meshtasticd: allowed (unit: %s)\n' \
                "$(systemctl is-enabled meshtasticd 2>&1 || true)"
            ;;
    esac
else
    printf 'sudo: not available\n'
fi

# --------------------------------------------------------------------------
sec "5. TCP 4403"
if tmo 3 bash -c 'exec 3<>/dev/tcp/127.0.0.1/4403' 2>/dev/null; then
    port=1
    printf '127.0.0.1:4403: OPEN\n'
else
    printf '127.0.0.1:4403: closed (normal while the LoRa rail is off)\n'
fi
if have ss; then
    ss -ltn 2>/dev/null | grep -E '(:4403|Local)' || true
fi
printf '\nprocess:\n'
if have pgrep; then
    pgrep -a -x meshtasticd || echo '  none'
else
    ps -eo pid,args 2>/dev/null | grep -E '[m]eshtasticd( |$)' | grep -v 'diag-meshtasticd' || echo '  none'
fi

# --------------------------------------------------------------------------
sec "6. recent journal"
if have journalctl; then
    journalctl -u meshtasticd -n 50 --no-pager 2>&1 | tail -50
    journalctl -u meshtasticd -n 200 --no-pager 2>/dev/null | grep -q 'start-limit-hit' && limit=1
    journalctl -u meshtasticd -n 200 --no-pager 2>/dev/null |
        grep -qE 'No sx1262 radio|SX126x init result -2|No radio' && noradio=1
else
    printf 'journalctl: not available\n'
fi

# --------------------------------------------------------------------------
sec "7. LoRa rail"
if have aiov2_ctl; then
    printf 'aiov2_ctl: %s\n' "$(command -v aiov2_ctl)"
    tmo 5 aiov2_ctl 2>&1 | grep -E '^(SDR|LORA|GPS|USB):' || true
else
    printf 'aiov2_ctl: NOT FOUND\n'
fi
if have pinctrl; then
    printf 'GPIO16: '
    tmo 3 pinctrl get 16 2>&1
else
    printf 'pinctrl: NOT FOUND\n'
fi

# --------------------------------------------------------------------------
sec "verdict"
if [ "$spi" = 0 ]; then
    printf '* SPI1 is not up: /dev/spidev1.0 does not exist.\n'
    printf '  Run ./install.sh aio, then reboot - device-tree overlays only\n'
    printf '  apply at boot.\n'
elif [ "$profile" = 0 ]; then
    printf '* meshtasticd has no AIO v2 radio profile. Run ./install.sh aio.\n'
elif [ "$sudo_ok" = 0 ]; then
    printf '* aiov2_ctl cannot start the daemon: sudo -n is denied for the\n'
    printf '  meshtasticd unit. Run ./install.sh aio to install the scoped\n'
    printf '  NOPASSWD rule, then try urf mesh again.\n'
    printf '  To confirm by hand:  aiov2_ctl LORA on && sudo systemctl start meshtasticd\n'
elif [ "$limit" = 1 ]; then
    printf '* systemd gave up on meshtasticd after a crash loop (start-limit-hit).\n'
    printf '  Clear it and retry:\n'
    printf '    sudo systemctl reset-failed meshtasticd\n'
    printf '    urf mesh\n'
elif [ "$noradio" = 1 ]; then
    printf '* meshtasticd cannot initialise the sx1262 (see the journal above).\n'
    printf '  Check the profile against the AIO v2 pin map, and that SPI1 is up.\n'
elif [ "$port" = 1 ]; then
    printf '* meshtasticd is listening on 4403 right now. If urf still failed,\n'
    printf '  run urf mesh again - the rail may have been off during the wait.\n'
else
    printf '* Everything urf checks is in place, but the daemon is not running.\n'
    printf '  Power the rail and start it by hand to capture the error:\n'
    printf '    aiov2_ctl LORA on\n'
    printf '    sudo systemctl start meshtasticd\n'
    printf '    journalctl -u meshtasticd -n 50 --no-pager\n'
fi

printf '\nreport saved to %s\n' "$REPORT" >&2
