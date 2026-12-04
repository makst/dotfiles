-- This Mac's saved mail views (docs/himalaya.md, "Saved views"): setup_machine copies this file to
-- ~/.config/dotfiles/himalaya-views.lua, where nvim's mail (config/nvim/lua/user/himalaya/mail.lua) reads it and
-- gS adds to it, so each Mac keeps its own set. A view is a mailbox with a search, listed first in ;@ and opened
-- by name with :Mail / `inbox`. One line per view, { name, account, mailbox, search[, kind] }: the mailbox as
-- himalaya's -m takes it (a name, an alias like archive, or a role like inbox), the search in its language (g/);
-- kind 'triage' groups the list by what inbox_triage suggested (docs/himalaya.md, "Triage"), and 'todo' marks
-- the view tasks land in: the sidebar lists those two under Triage (the groups, then todo) and every other view
-- under Filters; each is still opened by name. A todo view without 'todo' stays under Filters: this file is
-- copied once, so add the field to your own copy by hand. A view of
-- an account this Mac doesn't have is left out. gS adds its line before the closing brace: keep that on a line
-- of its own. checks/nvim.lua ("views") checks this starting set: each account one of
-- config/himalaya/config.toml's, each name used once per account.
return {
  { 'unread', 'gmail', 'inbox', 'is:unread' },
  { 'triage', 'gmail', 'inbox', 'is:unread', 'triage' },
  { 'todo', 'gmail', 'archive', 'is:flagged', 'todo' },
  { 'starred', 'gmail', 'archive', 'is:flagged' },
  { 'attachments', 'gmail', 'inbox', 'has:attachment date:2w' },
  { 'unread', 'posteo', 'inbox', 'is:unread' },
  { 'triage', 'posteo', 'inbox', 'is:unread', 'triage' },
  { 'todo', 'posteo', 'inbox', 'is:flagged', 'todo' },
  { 'starred', 'posteo', 'inbox', 'is:flagged' },
  { 'Services unread', 'posteo', 'INBOX.Services', 'is:unread' },
}
