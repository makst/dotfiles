#!/usr/bin/env zsh
# Shell functions for Slack with slackcli (docs/slack.md). Sourced by .zshrc with the rest of
# zsh/functions/*.zsh; each function's comment says what it does. There's no setup step: slackcli keeps its
# logins itself, in the Keychain when logged in with --secret-backend keychain (docs/slack.md, "Once per Mac").

# slack [<workspace>] [<view> | unread | dms | … | '#<channel>' | <search>]: what's unread in the default
# workspace, or another workspace, one of this Mac's views (~/.config/dotfiles/slack-views.lua), a source like
# the unread DMs, a channel or a search, in nvim's Slack (config/nvim/lua/user/slack).
# Quote a #channel: unquoted, zsh reads the # as the start of a comment.
function slack() {
  tmux_pane_as slack nvim "+Slack $*"
}
