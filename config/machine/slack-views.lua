-- This Mac's saved Slack views (docs/slack.md, "Views"): setup_machine copies this file to
-- ~/.config/dotfiles/slack-views.lua, where nvim's Slack (config/nvim/lua/user/slack/chat.lua) reads it and gS
-- adds to it, so each Mac keeps its own set; until it's there, nvim reads this one. A view is a list saved under
-- a name, listed first in ;# and opened by name with :Slack / `slack`. One line per view, { name, workspace,
-- source }: the workspace as `slackcli auth list` names it, or '*' for every workspace; the source as :Slack
-- takes it: unread, triage (unread, grouped by what inbox_triage suggested), channels, dms, mentions, threads,
-- saved (Later), a #channel, a conversation's id, or a search in Slack's language (g/). The sidebar lists the
-- views under Filters, except the triage source (its Triage section stands for it) and the view named todo (the
-- last entry of Triage); every view is still opened by name. gS adds its line before the closing brace: keep
-- that on a line of its own.
-- checks/nvim.lua ("views") checks this starting set: every workspace '*' (the repo can't name one), each name
-- used once.
return {
  { 'unread', '*', 'unread' },
  { 'triage', '*', 'triage' },
  { 'todo', '*', 'saved' },
  { 'DMs', '*', 'dms' },
  { 'mentions', '*', 'mentions' },
  { 'threads', '*', 'threads' },
  { 'channels', '*', 'channels' },
  { 'saved', '*', 'saved' },
}
