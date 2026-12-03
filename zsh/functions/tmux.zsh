#!/usr/bin/env zsh
# Shell functions for tmux (config/tmux, docs/tmux.md). Sourced by .zshrc with the rest of
# zsh/functions/*.zsh; each function's comment says what it does.

# setup_tmux: links ~/.config/tmux and installs tpm and the plugins tmux.conf lists.
function setup_tmux() {
  mkdir -p "$HOME/.config"
  keep_real "$HOME/.config/tmux" && ln -sfn "$real_script_dir/config/tmux" "$HOME/.config/tmux" || return
  # the config used to live in ~/.tmux.conf, which tmux would still prefer
  [[ -L ~/.tmux.conf ]] && rm ~/.tmux.conf

  # plugin manager; the plugins themselves are listed in config/tmux/tmux.conf
  [[ ! -d ~/.tmux/plugins/tpm ]] && git clone https://github.com/tmux-plugins/tpm ~/.tmux/plugins/tpm
  ~/.tmux/plugins/tpm/bin/install_plugins
}

# tmux_pane_as <name> <command> [args]: runs the command with its tmux pane named <name>, for a tool that runs
# inside another program: `slack` and `inbox` are nvim, and their window should say which. It sets the pane's
# @pane-as, which @pane-name in config/tmux/tmux.conf shows in place of the program, and clears it when the
# command ends. Outside tmux it only runs the command.
function tmux_pane_as() {
  local name=$1
  shift
  [[ -n $TMUX_PANE ]] && tmux set -p -t $TMUX_PANE @pane-as $name 2> /dev/null
  {
    "$@"
  } always {
    [[ -n $TMUX_PANE ]] && tmux set -p -u -t $TMUX_PANE @pane-as 2> /dev/null
  }
}
