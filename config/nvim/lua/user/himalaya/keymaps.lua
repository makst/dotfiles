-- Mail's keys: ;@ and ,@ everywhere, and the keys of the list and reader buffers, which user/himalaya/mail sets
-- through list_keys and read_keys when it makes one. Loaded by user/himalaya/init.lua. ;? shows them all.
--
-- In the list and the reader the letters are Gmail's own shortcuts where vim's would edit text, which these
-- read-only buffers don't: r reply, a reply all, f forward, c compose, s star, U unread; e is done (read), as in
-- Slack, not Gmail's archive: M moves, to the archive too. Unread means not handled yet. vim keeps
-- j/k, gg/G, ctrl-d/u, / and v; dd deletes, as it deletes a line; gf goes to the attachments, as vim's goes to a
-- file. g/ searches the mailbox and gS saves the
-- search as a view. ]] / [[ are next / previous (a page in the
-- list, a row of the list in the reader), za opens and folds (a thread or run in the list; a mail of a thread or
-- quoted text in the reader), q closes, ,e shows / hides the sidebar (the file tree's key: it is that tab's
-- tree). f, e and M give up vim's find, end-of-word and middle-of-window.
local M = {}

local function mail() return require('user.himalaya.mail') end

-- shared(buf): the actions the list and the reader both have
local function shared(buf)
  local function map(mode, lhs, rhs, desc) vim.keymap.set(mode, lhs, rhs, { buffer = buf, nowait = true, desc = 'Mail: ' .. desc }) end
  map('n', 'r', function() mail().write('reply') end, 'reply')
  map('n', 'a', function() mail().write('reply', true) end, 'reply to everyone')
  map('n', 'f', function() mail().write('forward') end, 'forward')
  map('n', 'c', function() mail().write('compose') end, 'write a new message')
  map({ 'n', 'x' }, 'e', function() mail().mark(true) end, 'done: mark read (stays in the mailbox; in the starred view: unstar too)')
  map({ 'n', 'x' }, 'M', function() mail().move() end, 'move to a mailbox (Gmail: a label; archive: All Mail)')
  map({ 'n', 'x' }, 's', function() mail().star() end, 'a task: star and mark read (all starred: unstar)')
  map({ 'n', 'x' }, 'U', function() mail().mark(false) end, 'not done: mark unread')
  map('n', 'dd', function() mail().delete() end, 'delete (to the trash)')
  map('x', 'd', function() mail().delete() end, 'delete the selected (to the trash)')
  map('n', 'u', function() mail().undo() end, 'undo the last e, s, U, M or dd')
  map('n', 'go', function() mail().browser() end, 'open the HTML in the browser')
  map('n', 'R', function() mail().reload() end, 'reload the list')
  map('n', 'g/', function() mail().search() end, 'search (from:, is:unread, has:attachment, date:2w …)')
  map('n', 'gS', function() mail().save_view() end, 'save the search as a view, for ;@ and :Mail')
  map('n', '<leader>n', function() mail().note() end, 'a note on the task: what to do, how (in the todo view)')
  map({ 'n', 'x' }, 'p', function() mail().hand_over() end, 'the task(s) to the inbox agent, which drafts an answer for r (in the todo view)')
  map('n', 'P', function() mail().follow_up() end, 'tell the inbox agent something about this task (not handed yet: as p)')
  map('n', 'gf', function() mail().files() end, 'the attachments in yazi (j/k with a preview, Enter opens one)')
  map('n', 'q', function() mail().close() end, 'close')
  map('n', '<leader>e', function() mail().sidebar() end, 'show / hide the sidebar of views and mailboxes')
end

-- list_keys(buf): the keys of a list buffer
function M.list_keys(buf)
  shared(buf)
  vim.keymap.set('n', '<CR>', function() mail().read() end, { buffer = buf, nowait = true, desc = 'Mail: read the message (in the drafts: write it)' })
  vim.keymap.set('n', ']]', function() mail().page(1) end, { buffer = buf, nowait = true, desc = 'Mail: next page' })
  vim.keymap.set('n', '[[', function() mail().page(-1) end, { buffer = buf, nowait = true, desc = 'Mail: previous page' })
  vim.keymap.set('n', 'za', function() mail().fold() end,
    { buffer = buf, nowait = true, desc = 'Mail: open or fold the thread or the run of one sender\'s mails' })
  vim.keymap.set('n', 'zR', function() mail().fold_all(true) end, { buffer = buf, nowait = true, desc = 'Mail: open every group' })
  vim.keymap.set('n', 'zM', function() mail().fold_all(false) end, { buffer = buf, nowait = true, desc = 'Mail: fold every group' })
end

-- read_keys(buf): the keys of a reader buffer
function M.read_keys(buf)
  shared(buf)
  vim.keymap.set('n', ']]', function() mail().step(1) end, { buffer = buf, nowait = true, desc = 'Mail: next row of the list' })
  vim.keymap.set('n', '[[', function() mail().step(-1) end, { buffer = buf, nowait = true, desc = 'Mail: previous row of the list' })
  vim.keymap.set('n', 'za', function() mail().fold() end,
    { buffer = buf, nowait = true, desc = 'Mail: open or fold the mail or quoted text under the cursor (on "earlier": every older mail)' })
  vim.keymap.set('n', 'ga', function() mail().attachments() end,
    { buffer = buf, nowait = true, desc = 'Mail: save the attachments to ~/Downloads' })
  vim.keymap.set('n', 'gx', function() mail().link() end,
    { buffer = buf, nowait = true, desc = 'Mail: open the link under the cursor (else the nearest on the line)' })
end

-- ;@: pick a mailbox and list it (Gmail: the labels too)
vim.keymap.set('n', ';@', function() mail().pick_mailbox() end, { desc = 'Mail: pick a mailbox and list it' })

-- ,@: write a new message
vim.keymap.set('n', '<leader>@', function() mail().write('compose') end, { desc = 'Mail: write a new message' })

return M
