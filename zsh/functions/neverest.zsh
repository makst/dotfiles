#!/usr/bin/env zsh
# Shell functions for mail sync with neverest (docs/neverest.md). Sourced by .zshrc with the rest of
# zsh/functions/*.zsh; each function's comment says what it does.

# setup_neverest: links neverest's shared settings (config/neverest/config.toml) as ~/.config/neverest/config.toml,
# and this Mac's logins (~/.config/dotfiles/neverest.toml, copied from config/machine by setup_machine) as
# ~/.neverestrc, which neverest merges on top. Makes the folder the mail stores go in, readable by you only.
# The logins file stays a commented-out template until you fill it in, and the stores stay empty until
# `neverest init` and the first sync (docs/neverest.md, "Once per Mac"): this step never connects to a server.
function setup_neverest() {
  mkdir -p ~/.config/neverest ~/.config/dotfiles ~/.local/state/neverest || return
  chmod 700 ~/.local/state/neverest || return
  keep_real ~/.config/neverest/config.toml &&
    ln -sfn "$real_script_dir/config/neverest/config.toml" ~/.config/neverest/config.toml || return
  [[ -e ~/.config/dotfiles/neverest.toml ]] ||
    cp "$real_script_dir/config/machine/neverest.toml" ~/.config/dotfiles/neverest.toml || return
  keep_real ~/.neverestrc && ln -sfn ~/.config/dotfiles/neverest.toml ~/.neverestrc
}
