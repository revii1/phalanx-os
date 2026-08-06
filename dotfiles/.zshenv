# Phalanx OS - environment for every zsh, interactive or not.
#
# PATH lives here and not in .zshrc for one reason: zsh reads .zshenv, then
# .zprofile, then .zshrc - and .zprofile is what starts Sway. A PATH exported
# from .zshrc is set *after* the compositor already has its environment, so
# Sway, waybar and everything the menus spawn would run without ~/.local/bin
# on PATH. That is invisible until something calls ucommander's siblings by
# name: waybar says `~/.local/bin/urf` and works, uCommander says `urf` and
# silently does nothing.
#
# .zshenv is the only file that is guaranteed to run before all of it.

# Guarded because .zshenv runs for every nested shell and script too, and a
# PATH that grows a copy of itself per shell is its own kind of bug.
case ":$PATH:" in
    *":$HOME/.local/bin:"*) ;;
    *) export PATH="$HOME/.local/bin:$PATH" ;;
esac

export EDITOR=hx
export VISUAL=hx
