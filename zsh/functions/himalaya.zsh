#!/usr/bin/env zsh
# Shell functions for mail with himalaya (docs/himalaya.md). Sourced by .zshrc with the rest of
# zsh/functions/*.zsh; each function's comment says what it does.

# setup_himalaya: links himalaya's shared settings (config/himalaya/config.toml) as
# ~/.config/himalaya/config.toml, and this Mac's accounts (~/.config/dotfiles/himalaya.toml, copied from
# config/machine by setup_machine) as ~/.himalayarc, which himalaya merges on top. The accounts file stays a
# commented-out template until you fill it in (docs/himalaya.md, "Once per Mac"). Also links zsh/bin/inbox_triage
# as ~/.local/bin/inbox_triage, which sorts the unread mail and Slack (docs/himalaya.md, "Triage"), and copies
# its starting rules (config/machine/inbox-rules.md) to ~/.config/dotfiles when this Mac has none.
function setup_himalaya() {
  mkdir -p ~/.config/himalaya ~/.config/dotfiles ~/.local/bin
  keep_real ~/.config/himalaya/config.toml &&
    ln -sfn "$real_script_dir/config/himalaya/config.toml" ~/.config/himalaya/config.toml || return
  [[ -e ~/.config/dotfiles/himalaya.toml ]] ||
    cp "$real_script_dir/config/machine/himalaya.toml" ~/.config/dotfiles/himalaya.toml || return
  keep_real ~/.himalayarc && ln -sfn ~/.config/dotfiles/himalaya.toml ~/.himalayarc || return
  [[ -e ~/.config/dotfiles/inbox-rules.md ]] ||
    cp "$real_script_dir/config/machine/inbox-rules.md" ~/.config/dotfiles/inbox-rules.md || return
  keep_real ~/.local/bin/inbox_triage && ln -sfn "$real_script_dir/zsh/bin/inbox_triage" ~/.local/bin/inbox_triage
}

# inbox [<account>] [<view> | <mailbox>]: the default account's inbox, or another account's, one of its saved
# views (~/.config/dotfiles/himalaya-views.lua) or a mailbox, in nvim's mail (config/nvim/lua/user/himalaya)
function inbox() {
  tmux_pane_as inbox nvim "+Mail $*"
}
