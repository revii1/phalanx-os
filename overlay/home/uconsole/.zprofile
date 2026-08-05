# Auto-start Sway on the console we get auto-logged into (tty1).
# Other TTYs and SSH sessions stay plain shells.
if [[ -z ${WAYLAND_DISPLAY-} && $(tty) == /dev/tty1 ]]; then
    export XDG_CURRENT_DESKTOP=sway
    export XDG_SESSION_TYPE=wayland
    export MOZ_ENABLE_WAYLAND=1
    exec sway
fi
