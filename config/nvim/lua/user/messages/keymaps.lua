-- The keys of the sidebar in mail's and Slack's tab (user/messages/sidebar), set when it makes its buffer, and of
-- the triage lists' groups (user/messages/triage). ,e in the lists and readers is in user/slack/keymaps and
-- user/himalaya/keymaps; here it hides the sidebar again. ;? shows them all.
--
-- They are the file tree's keys where there is one (Enter and l open, q closes, R reads again), so the sidebar
-- is learnt with the tree; j/k, za and the rest are nvim's own. g/ is the lists' search that narrows and stays
-- (mail's and Slack's g/), here on one section; o has no family to join (docs/design.md, "Same key, every layer").
local M = {}

local function sidebar() return require('user.messages.sidebar') end

-- sidebar_keys(buf): the keys of a sidebar buffer
function M.sidebar_keys(buf)
  local function map(lhs, rhs, desc) vim.keymap.set('n', lhs, rhs, { buffer = buf, nowait = true, desc = 'Sidebar: ' .. desc }) end
  map('<CR>', function() sidebar().activate() end, 'open the entry in the list on the right (a section: fold it; a filter: switch it)')
  map('l', function() sidebar().activate() end, 'open the entry in the list on the right (a section: fold it; a filter: switch it)')
  map('R', function() sidebar().reload() end, 'read the counts again')
  map('o', function() sidebar().cycle_order() end, "the section's next order (most unread, name, …)")
  map('g/', function() sidebar().search() end, "search the section: narrows it, stays until an empty search")
  map('q', function() sidebar().close() end, 'close the tab')
  map('<leader>e', function() sidebar().hide() end, 'hide the sidebar')
end

-- triage_keys(buf, select): ip and ap in a triage list (user/messages/triage) or mail's list of one sender
-- (grouped by type) select the group under the cursor instead of a paragraph, so vip e takes a group at once: vim's own grammar, a group being the list's paragraph
function M.triage_keys(buf, select)
  for _, obj in ipairs({ 'ip', 'ap' }) do
    vim.keymap.set({ 'x', 'o' }, obj, select, { buffer = buf, desc = 'Messages: the group under the cursor (triage, a sender)' })
  end
end

return M
