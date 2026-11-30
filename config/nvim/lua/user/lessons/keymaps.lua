-- The keys of the lessons reader (user/lessons/lessons), set on its list and reader buffers and on the window
-- that rewords a lesson. ;? shows them all.
--
-- The verbs are vim's: a adds (append), cc changes the text first, dd drops (as it deletes a line, and a
-- message in mail and Slack), u undoes the last add or drop, q closes, as in mail's and Slack's lists; j/k go
-- from lesson to lesson in the list and Enter goes into the reader, as Enter reads a message there.
local M = {}

local function lessons() return require('user.lessons.lessons') end

-- keys(buf): the keys of the list and the reader
function M.keys(buf)
  local function map(lhs, rhs, desc) vim.keymap.set('n', lhs, rhs, { buffer = buf, nowait = true, desc = 'Lessons: ' .. desc }) end
  map('a', function() lessons().add(false) end, 'add the lesson to its file')
  map('A', function() lessons().add(true) end, 'add the lesson to its file and open the file there')
  map('cc', function() lessons().reword() end, 'reword the lesson, then :w adds it')
  map('dd', function() lessons().drop() end, 'drop the lesson')
  map('u', function() lessons().undo() end, 'undo the last add or drop')
  map('q', function() lessons().close() end, 'close the lessons')
end

-- list_keys(buf): the keys of the list
function M.list_keys(buf)
  M.keys(buf)
  local function map(lhs, rhs, desc) vim.keymap.set('n', lhs, rhs, { buffer = buf, nowait = true, desc = 'Lessons: ' .. desc }) end
  map('j', function() lessons().step(1) end, 'next lesson')
  map('k', function() lessons().step(-1) end, 'previous lesson')
  map('<CR>', function() lessons().focus_reader() end, 'into the reader, to scroll the lesson')
end

-- reword_keys(buf): the keys of the window that rewords a lesson (:w adds it)
function M.reword_keys(buf)
  vim.keymap.set('n', 'q', '<cmd>bwipeout!<cr>', { buffer = buf, nowait = true, desc = 'Lessons: close without adding' })
end

return M
