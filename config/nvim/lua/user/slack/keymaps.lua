-- Slack's keys: ;# and ,# everywhere, and the keys of the list and reader buffers, which user/slack/chat sets
-- through list_keys and read_keys when it makes one. Loaded by user/slack/init.lua. ;? shows them all.
--
-- They are mail's keys (user/himalaya/keymaps.lua) for the same actions, so one set is learnt for both: r reply
-- (in the thread), c write a new message (in the channel), e done (unread: the conversation marked read; a
-- channel: read up to here; Later: completed), s a task (saved for later, then read as e marks it), U unread
-- from here, g/ search, gS save the list as a view, R reload, ]] / [[ next / previous (a page in the list, a
-- message in the reader), go open it in Slack, gf the files in yazi (the whole thread's), q close, ,e show / hide
-- the sidebar (the file tree's key: it is that tab's tree). + reacts and - takes your reaction away, gc shows
-- the message in its channel (Ctrl-o back), which mail has no use for, and u undoes the last e, s or U. E edits
-- your own message (Slack's own shortcut for it; vim's E, end of a WORD, has no use in a read-only list) and dd
-- deletes it, as dd deletes in mail, asking first; both only on a message of yours.
local M = {}

local function chat() return require('user.slack.chat') end

-- shared(buf): the actions the list and the reader both have
local function shared(buf)
  local function map(lhs, rhs, desc) vim.keymap.set('n', lhs, rhs, { buffer = buf, nowait = true, desc = 'Slack: ' .. desc }) end
  map('r', function() chat().write('reply') end, 'reply in the thread')
  map('c', function() chat().write('compose') end, 'write a new message in the channel')
  map('e', function() chat().done() end, 'done: the conversation read (a channel: up to here; Later: completed); the reader stays on it')
  map('s', function() chat().save() end, 'a task: save for later and mark read as e does; the reader stays on it')
  map('U', function() chat().unread() end, 'mark the channel unread from this message')
  map('u', function() chat().undo() end, 'undo the last e, s or U: the read cursor and Later as Slack had them')
  map('E', function() chat().edit() end, 'edit your own message (:w saves it; on someone else\'s it says so; in the scheduled list: a message nvim holds for Later)')
  map('dd', function() chat().delete() end, 'delete your own message, after a y/N: it can\'t be taken back, u doesn\'t undo it (in the scheduled list: cancel the message)')
  map('+', function() chat().react() end, 'react with an emoji, picked from a list')
  map('-', function() chat().unreact() end, 'take one of your reactions away (more than one: pick it)')
  map('go', function() chat().browser() end, 'open the message in Slack')
  -- gc is nvim's comment operator, which a message list and reader have no use for
  map('gc', function() chat().in_channel() end, 'the message in its channel, with what was said around it (Ctrl-o: back)')
  map('<leader>n', function() chat().note() end, 'a note on the task: what to do, how (in the todo view)')
  map('p', function() chat().hand_over() end, 'the task to the inbox agent, which drafts an answer for r (in the todo view)')
  map('P', function() chat().follow_up() end, 'tell the inbox agent something about this task (not handed yet: as p)')
  map('gf', function() chat().files() end, "the thread's files in yazi (j/k with a preview, Enter opens one)")
  map('R', function() chat().reload() end, 'reload the list (in the reader: the thread, from Slack)')
  map('g/', function() chat().search() end, 'search (from:@alice in:#channel has:link after:2026-11-01 …)')
  map('gS', function() chat().save_view() end, 'save the list as a view, for ;# and :Slack')
  map('q', function() chat().close() end, 'close')
  map('<leader>e', function() chat().sidebar() end, 'show / hide the sidebar of views and unread conversations')
end

-- list_keys(buf): the keys of a list buffer
function M.list_keys(buf)
  shared(buf)
  vim.keymap.set('n', '<CR>', function() chat().read() end, { buffer = buf, nowait = true, desc = 'Slack: read the message and its thread' })
  -- on a selection (vip in ★ triage: a group), once for each conversation in it, as mail's e and s work on one
  vim.keymap.set('x', 'e', function() chat().done_selection() end, { buffer = buf, nowait = true, desc = 'Slack: done, each conversation in the selection' })
  vim.keymap.set('x', 's', function() chat().save_selection() end, { buffer = buf, nowait = true, desc = 'Slack: a task, each conversation in the selection' })
  vim.keymap.set('x', 'p', function() chat().hand_over_selection() end, { buffer = buf, nowait = true, desc = 'Slack: the selected tasks to the inbox agent (in the todo view)' })
  vim.keymap.set('n', ']]', function() chat().page(1) end, { buffer = buf, nowait = true, desc = 'Slack: next page (a channel: older)' })
  vim.keymap.set('n', '[[', function() chat().page(-1) end, { buffer = buf, nowait = true, desc = 'Slack: previous page (a channel: newer)' })
end

-- read_keys(buf): the keys of a reader buffer
function M.read_keys(buf)
  shared(buf)
  vim.keymap.set('n', ']]', function() chat().step(1) end, { buffer = buf, nowait = true, desc = 'Slack: next message' })
  vim.keymap.set('n', '[[', function() chat().step(-1) end, { buffer = buf, nowait = true, desc = 'Slack: previous message' })
  vim.keymap.set('n', 'gx', function() chat().link() end, { buffer = buf, nowait = true, desc = 'Slack: open the link under the cursor' })
end

-- ;#: pick a saved view or a conversation and list it
vim.keymap.set('n', ';#', function() chat().pick() end, { desc = 'Slack: pick a view, channel or DM and open it' })

-- ,#: write a new message to a conversation picked from the list
vim.keymap.set('n', '<leader>#', function()
  chat().pick('write to', function(ws, channel) chat().write('compose', ws, channel) end)
end, { desc = 'Slack: write a new message' })

return M
