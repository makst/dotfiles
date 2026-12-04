-- This Mac's saved Slack views and filters (docs/slack.md, "Views"): setup_machine copies this file to
-- ~/.config/dotfiles/slack-views.lua, where nvim's Slack (config/nvim/lua/user/slack/chat.lua) reads it and gS
-- adds to it, so each Mac keeps its own set; until it's there, nvim reads this one. One line each, { name,
-- workspace, source }: the workspace as `slackcli auth list` names it, or '*' for every workspace; the source as
-- :Slack takes it.
-- A line whose source is dms, channels or mentions is a filter (user/slack/filters): no list of its own, a
-- switch in the sidebar's Filters that narrows whatever is open (the unread list, the triage list, a
-- conversation: mentions only; not Later, a search or the threads), several at once; dms and channels both on
-- is every kind again. `slack <name>` opens the unread list with it alone on. The name is what the sidebar and
-- the list's bar show.
-- Any other line is a view, a list saved under a name, its source unread, triage (unread, grouped by what
-- inbox_triage suggested), threads, saved (Later), scheduled (the messages waiting to go, after :w and Later; dd
-- cancels one, E edits one; nvim holds and sends them), a #channel, a conversation's id, or a search in Slack's
-- language (g/): listed first in ;#, opened by name with :Slack / `slack`, and in the sidebar under Views, except
-- the triage source (its Triage section stands for it) and the view named todo (the last entry of Triage).
-- A Mac's own ~/.config/dotfiles/slack-views.lua is never rewritten: add the scheduled line by hand, as for todo.
-- gS adds its line before the closing brace: keep that on a line of its own.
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
  { 'scheduled', '*', 'scheduled' },
}
