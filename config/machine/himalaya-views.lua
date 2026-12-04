-- This Mac's saved mail views and filters (docs/himalaya.md, "Saved views"): setup_machine copies this file to
-- ~/.config/dotfiles/himalaya-views.lua, where nvim's mail (config/nvim/lua/user/himalaya/mail.lua) reads it and
-- gS adds to it, so each Mac keeps its own set. One line each, { name, account, mailbox, search[, kind] }: the
-- mailbox as himalaya's -m takes it (a name, an alias like archive, or a role like inbox), the search in its
-- language (g/).
-- A line whose mailbox is '*' is a filter: no place of its own, its search is switched on and off in the
-- sidebar's Filters and added to the search of whatever list is open (a mailbox, a sender, the triage list, a
-- view; not the todo or starred list), several at once; `inbox <name>` opens the inbox with it alone on.
-- Any other line is a view, a mailbox with a search: listed first in ;@, opened by name with :Mail / `inbox`,
-- and in the sidebar under Views, or, with kind 'triage' (the list grouped by what inbox_triage suggested,
-- docs/himalaya.md, "Triage") or 'todo' (the view tasks land in), under Triage. This file is copied once:
-- add a filter or a field to your own copy by hand. A line of an account this Mac doesn't have is left out.
-- gS adds its line before the closing brace: keep that on a line of its own. checks/nvim.lua ("views") checks
-- this starting set: each account one of config/himalaya/config.toml's, each name used once per account, a
-- filter without a kind.
return {
  { 'unread', 'gmail', '*', 'is:unread' },
  { 'starred', 'gmail', '*', 'is:flagged' },
  { 'attachments', 'gmail', '*', 'has:attachment' },
  { 'last 2 weeks', 'gmail', '*', 'date:2w' },
  { 'triage', 'gmail', 'inbox', 'is:unread', 'triage' },
  { 'todo', 'gmail', 'archive', 'is:flagged', 'todo' },
  { 'unread', 'posteo', '*', 'is:unread' },
  { 'starred', 'posteo', '*', 'is:flagged' },
  { 'attachments', 'posteo', '*', 'has:attachment' },
  { 'last 2 weeks', 'posteo', '*', 'date:2w' },
  { 'triage', 'posteo', 'inbox', 'is:unread', 'triage' },
  { 'todo', 'posteo', 'inbox', 'is:flagged', 'todo' },
  { 'Services unread', 'posteo', 'INBOX.Services', 'is:unread' },
}
