# Auto-start Sway on the console we get auto-logged into (tty1).
# Other TTYs and SSH sessions stay plain shells.
#
# THIS IS THE FALLBACK PATH, not the normal one. Since the login screen landed,
# greetd owns tty1: it authenticates you and runs /usr/local/bin/phalanx-session
# under /bin/sh, which never reads this file - greetd does not start your login
# shell. So on a machine with greetd the test below is false (there is no getty
# on tty1 to log in through) and nothing here runs.
#
# It stays because `./install.sh system` still sets up the old getty autologin
# on a machine where greetd is missing, and because that is the shape of "I
# removed the login manager": disable greetd, re-enable getty@tty1 with the
# autologin drop-in, and this is what starts the session again.
#
# Whatever changes here about the session's environment has to change in
# /usr/local/bin/phalanx-session too - that is the same three exports on the
# greetd path.
if [[ -z ${WAYLAND_DISPLAY-} && $(tty) == /dev/tty1 ]]; then
    export XDG_CURRENT_DESKTOP=sway
    export XDG_SESSION_TYPE=wayland
    export MOZ_ENABLE_WAYLAND=1

    # Deliberately not `exec sway`: if Sway dies you land in a shell on tty1
    # with a log to read, instead of an invisible getty restart loop.
    mkdir -p "$HOME/.local/state"
    sway >"$HOME/.local/state/sway.log" 2>&1
    sway_status=$?
    if (( sway_status != 0 )); then
        print -P "%F{red}sway exited with status $sway_status%f - log: ~/.local/state/sway.log"
        tail -n 15 "$HOME/.local/state/sway.log"
    fi
fi
