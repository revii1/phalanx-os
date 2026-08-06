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
zstyle ':completion:*' menu select
zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}'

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
