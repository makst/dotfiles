-- The keys of the sidebar in mail's and Slack's tab (user/messages/sidebar), set when it makes its buffer. ,e in
-- the lists and readers is in user/slack/keymaps and user/himalaya/keymaps; here it hides the sidebar again.
-- ;? shows them all.
--
-- They are the file tree's keys where there is one (Enter and l open, q closes, R reads again), so the sidebar
-- is learnt with the tree; j/k, za and the rest are nvim's own.
local M = {}

local function sidebar() return require('user.messages.sidebar') end

-- sidebar_keys(buf): the keys of a sidebar buffer
function M.sidebar_keys(buf)
  local function map(lhs, rhs, desc) vim.keymap.set('n', lhs, rhs, { buffer = buf, nowait = true, desc = 'Sidebar: ' .. desc }) end
  map('<CR>', function() sidebar().activate() end, 'open the entry in the list on the right (a section: fold it)')
  map('l', function() sidebar().activate() end, 'open the entry in the list on the right (a section: fold it)')
  map('R', function() sidebar().reload() end, 'read the counts again')
  map('q', function() sidebar().close() end, 'close the tab')
  map('<leader>e', function() sidebar().hide() end, 'hide the sidebar')
end

return M
