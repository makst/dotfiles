#!/usr/bin/env zsh
# Shell functions for mail with himalaya (docs/himalaya.md). Sourced by .zshrc with the rest of
# zsh/functions/*.zsh; each function's comment says what it does.

# setup_himalaya: links himalaya's shared settings (config/himalaya/config.toml) as
# ~/.config/himalaya/config.toml, and this Mac's accounts (~/.config/dotfiles/himalaya.toml, copied from
# config/machine by setup_machine) as ~/.himalayarc, which himalaya merges on top. The accounts file stays a
# commented-out template until you fill it in (docs/himalaya.md, "Once per Mac").
function setup_himalaya() {
  mkdir -p ~/.config/himalaya ~/.config/dotfiles
  keep_real ~/.config/himalaya/config.toml &&
    ln -sfn "$real_script_dir/config/himalaya/config.toml" ~/.config/himalaya/config.toml || return
  [[ -e ~/.config/dotfiles/himalaya.toml ]] ||
    cp "$real_script_dir/config/machine/himalaya.toml" ~/.config/dotfiles/himalaya.toml || return
  keep_real ~/.himalayarc && ln -sfn ~/.config/dotfiles/himalaya.toml ~/.himalayarc
}

# inbox [<account>] [<view> | <mailbox>]: the default account's inbox, or another account's, one of its saved
# views (~/.config/dotfiles/himalaya-views.lua) or a mailbox, in nvim's mail (config/nvim/lua/user/himalaya)
function inbox() {
  nvim "+Mail $*"
}
