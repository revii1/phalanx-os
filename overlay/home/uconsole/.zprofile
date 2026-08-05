# Auto-start Sway on the console we get auto-logged into (tty1).
# Other TTYs and SSH sessions stay plain shells.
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
