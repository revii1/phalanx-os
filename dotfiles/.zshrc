# Phalanx OS - minimal zsh setup. Kept small on purpose; the terminal should
# be up before you notice it started.

# Presence of this file also stops zsh-newuser-install from nagging on first login.

# PATH, EDITOR and VISUAL are in .zshenv, which runs before .zprofile starts
# Sway - setting them here would leave the graphical session without them.

# --- History ---
HISTFILE="$HOME/.local/state/zsh_history"
HISTSIZE=10000
SAVEHIST=10000
setopt HIST_IGNORE_ALL_DUPS HIST_IGNORE_SPACE SHARE_HISTORY

# --- Completion ---
autoload -Uz compinit && compinit -d "$HOME/.local/state/zcompdump"
zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}'

# Tab hands the candidate list to fzf instead of drawing zsh's own menu, so
# completing is the same motion as everything else on this machine: a list you
# type to narrow. Installed by `install.sh tools` - Debian ships fzf but not
# this plugin.
#
# Both zstyles are load-bearing, not decoration:
#
#   menu no      fzf-tab can only take over if zsh's menu is out of the way.
#                Leave `menu select` in place and you get the old menu with
#                fzf-tab silently never firing - which looks like a failed
#                install and is not one.
#   list-colors  what fzf paints the list with. LS_COLORS is filled in here
#                for that and nothing else: `ls --color=auto` carries its own
#                defaults and never needed the variable.
#
# The fallback is the same bargain the prompt makes below. `install.sh
# dotfiles` can land before `tools` has run, or run without it entirely, and a
# Tab key that opens nothing at all is worse than one that opens a plain menu.
if [[ -r /usr/local/share/fzf-tab/fzf-tab.plugin.zsh ]] && (( $+commands[fzf] )); then
    zstyle ':completion:*' menu no
    zstyle ':completion:*:descriptions' format '[%d]'
    # One fork per interactive shell, and only when nothing has set this
    # already - the alternative is a monochrome picker on the screen where you
    # are choosing between forty filenames.
    [[ -z ${LS_COLORS:-} ]] && (( $+commands[dircolors] )) && eval "$(dircolors -b)"
    zstyle ':completion:*' list-colors ${(s.:.)LS_COLORS}
    source /usr/local/share/fzf-tab/fzf-tab.plugin.zsh
else
    zstyle ':completion:*' menu select
fi

# --- Suggestions ---
# Grey ghost text of the most recent history line that starts with what you
# have typed; Right or End takes it, anything else ignores it.
#
# AFTER fzf-tab, and that order is load-bearing: both wrap zle widgets, and
# the one that wraps second has to be able to see the other's version. Swapped
# round, Tab and the suggestions start eating each other.
#
# Strategy stays `history` alone. The `completion` strategy asks the completion
# system for a suggestion on every keystroke, which on this CPU is a stutter
# you can feel - and "it remembers what I type" is the history strategy by
# definition. SHARE_HISTORY above is what makes it remember across terminals.
if [[ -r /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh ]]; then
    ZSH_AUTOSUGGEST_STRATEGY=(history)
    # A palette slot, not a hex code - same reason starship.toml names its
    # colours: it resolves through foot.ini, so retheming the terminal moves
    # the ghost text with it. 8 is bright black, #666666 there.
    ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=8'
    source /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh
fi

# --- Keys (handheld keyboard: Home/End/Del actually work) ---
bindkey -e
bindkey '^[[H' beginning-of-line
bindkey '^[[F' end-of-line
bindkey '^[[3~' delete-char

# --- Prompt ---
# starship when it is installed, the built-in one when it is not. The fallback
# is not ceremony: `install.sh dotfiles` runs before `packages` has necessarily
# succeeded, and a shell that comes up with a bare "%" because one binary is
# missing is a bad place to be on a machine whose only other terminal is this
# one. The two look deliberately alike - user@host, path, red prompt.
if command -v starship >/dev/null; then
    eval "$(starship init zsh)"
else
    autoload -Uz colors && colors
    PROMPT='%F{red}%n%f@%F{white}%m%f %F{cyan}%~%f %F{red}>%f '
fi

# --- Aliases ---
alias ls='ls --color=auto'
alias ll='ls -lah'
alias grep='grep --color=auto'
alias e='hx'
alias f='yazi'
alias wifi='nmtui'
