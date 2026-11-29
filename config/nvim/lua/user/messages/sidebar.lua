-- The sidebar of mail's and Slack's tab (docs/slack.md, docs/himalaya.md): a window on the left, 30 columns,
-- listing what needs reading at a glance (the views and what has unread messages) as sections you can fold,
-- the entry of the list on the right marked, each with a badge. Used by user/slack/chat and user/himalaya/mail,
-- which give it what to show; the keys in it are in user/messages/keymaps, the colours in user/messages/config.
-- It holds nothing of mail or Slack: ;# and ;@ stay the way to any conversation or mailbox by name.
--
--   sidebar.show(kind, provider[, focus])
--                        the sidebar in this tab, left of every window, unless it was hidden here with toggle;
--                        focus: also moves into it. kind ('slack', 'mail') names the tool, provider is what it
--                        shows, a table of functions the tool owns:
--                          title()     the bar above it, asked again at each refresh
--                          sections()  { { name, note, entries = { { id, text, badge, mentions, unread,
--                                      current, open } } } }: note a dim line under the header (loading…),
--                                      badge the count as text, mentions true to colour it as a mention,
--                                      unread true to make the entry bold, current true for the list on the
--                                      right, open() what Enter does (it opens the list in the right window)
--                          reload()    what R does: asks for the counts again
--                          close()     what q does: closes the tab (the tool's own close of its list)
--   sidebar.toggle(kind, provider)   ,e: shows it and moves into it, or hides it (and stays hidden in this tab)
--   sidebar.refresh(kind)            draws it again, in every tab that has one of this kind: the list on the
--                                    right changed, or counts came
--   sidebar.shown(kind)              whether one is open, so the tool needn't ask for counts nobody sees
--   sidebar.hide([tab])              closes it (the tab's list closing calls this, so q closes the tab)
--   sidebar.activate() / sidebar.reload() / sidebar.close()
--                        what Enter, R and q do in the sidebar buffer (user/messages/keymaps calls them)
-- Section headers are written in capitals, a blank line above each but the first; counts are bold text lined up
-- on the right, a mention's in the warning colour. Folds are manual (za, zc, zo, zM, zR as anywhere): a section's folded state is read before the buffer is drawn
-- again and put back after, so counts arriving don't open it. A tab whose last other window closes closes with
-- the sidebar. Its filetype is messages-sidebar (lualine.lua gives it the same status line as the lists).
local M = {}

local ns = vim.api.nvim_create_namespace('user.messages.sidebar')
local bar_ns = vim.api.nvim_create_namespace('user.messages.sidebar.current')
local width = 30

-- bars[tab] = { kind, provider, buf, win, hidden, rows, collapsed }: the tab's sidebar. rows[line] is what each
-- line is: { header = name } or { entry = entry }; collapsed[name] is true for a section folded.
local bars = {}

local function tab_bar(tab)
  local b = bars[tab or vim.api.nvim_get_current_tabpage()]
  if b and b.win and vim.api.nvim_win_is_valid(b.win) and vim.api.nvim_win_get_buf(b.win) == b.buf then return b end
end

-- fit(text, columns): text cut with … to columns display columns
local function fit(text, columns)
  text = (text or ''):gsub('[\r\n\t]', ' ')
  if vim.fn.strdisplaywidth(text) <= columns then return text end
  while vim.fn.strdisplaywidth(text) > columns - 1 do text = vim.fn.strcharpart(text, 0, vim.fn.strchars(text) - 1) end
  return text .. '…'
end

-- foldtext(): a folded section's line: its header with ▸ (the count is the view's above, not repeated here)
function M.foldtext()
  return (vim.fn.getline(vim.v.foldstart):gsub('^▾', '▸'))
end

-- render(b): writes the sidebar's lines, its extmarks and its folds
local function render(b)
  if not (vim.api.nvim_buf_is_valid(b.buf) and vim.api.nvim_win_is_valid(b.win)) then return end
  vim.wo[b.win].winbar = ' ' .. b.provider.title() .. '%=,e hides '
  -- what to put back: the folded sections, the entry under the cursor
  if b.rows then
    vim.api.nvim_win_call(b.win, function()
      for line, row in pairs(b.rows) do
        if row.header then b.collapsed[row.header] = vim.fn.foldclosed(line) ~= -1 end
      end
    end)
  end
  local under = b.rows and b.rows[vim.api.nvim_win_get_cursor(b.win)[1]]
  local lines, rows, ranges, marks = {}, {}, {}, {}
  for _, section in ipairs(b.provider.sections()) do
    if #lines > 0 then table.insert(lines, '') end
    table.insert(lines, '▾ ' .. vim.fn.toupper(section.name))
    rows[#lines] = { header = section.name }
    local first = #lines
    if section.note then
      table.insert(lines, '  ' .. section.note)
      table.insert(marks, { #lines - 1, 'note' })
    end
    for _, e in ipairs(section.entries or {}) do
      local badge = e.badge and (e.badge .. ' ') or ''
      -- the sign column takes 2 of the width, the indent 2, the badge and a space after the text
      local room = width - 2 - 2 - (badge ~= '' and vim.fn.strdisplaywidth(badge) + 1 or 0)
      table.insert(lines, '  ' .. fit(e.text, room))
      rows[#lines] = { entry = e }
      table.insert(marks, { #lines - 1, 'entry', e, badge })
    end
    table.insert(ranges, { first, #lines, section.name })
  end
  vim.bo[b.buf].modifiable = true
  vim.api.nvim_buf_set_lines(b.buf, 0, -1, false, lines)
  vim.bo[b.buf].modifiable, vim.bo[b.buf].modified = false, false
  vim.api.nvim_buf_clear_namespace(b.buf, ns, 0, -1)
  vim.api.nvim_buf_clear_namespace(b.buf, bar_ns, 0, -1)
  for line in pairs(rows) do
    if rows[line].header then
      vim.api.nvim_buf_set_extmark(b.buf, ns, line - 1, 0, { end_col = #lines[line], hl_group = 'MessagesSideHead' })
    end
  end
  for _, m in ipairs(marks) do
    local l, e = m[1], m[3]
    if m[2] == 'note' then
      vim.api.nvim_buf_set_extmark(b.buf, ns, l, 0, { end_col = #lines[l + 1], hl_group = 'MessagesSideNote' })
    else
      if e.unread then
        vim.api.nvim_buf_set_extmark(b.buf, ns, l, 0, { end_col = #lines[l + 1], hl_group = 'MessagesSideUnread' })
      end
      if e.current then
        vim.api.nvim_buf_set_extmark(b.buf, bar_ns, l, 0, { sign_text = '▎', sign_hl_group = 'MessagesBar',
          end_col = #lines[l + 1], hl_group = 'MessagesSideCurrent', priority = 150 })
      end
      if m[4] ~= '' then
        vim.api.nvim_buf_set_extmark(b.buf, ns, l, 0, { virt_text = { { m[4], e.mentions and 'MessagesBadgeMention' or 'MessagesBadge' } },
          virt_text_pos = 'right_align' })
      end
    end
  end
  b.rows = rows
  vim.api.nvim_win_call(b.win, function()
    vim.cmd('normal! zE')
    for _, r in ipairs(ranges) do
      if r[2] > r[1] then
        vim.cmd(string.format('%d,%dfold', r[1], r[2]))
        if not b.collapsed[r[3]] then vim.cmd(string.format('%dfoldopen', r[1])) end
      end
    end
  end)
  -- the cursor back on its entry (by id), else where it was
  local at = vim.api.nvim_win_get_cursor(b.win)[1]
  if under and under.entry then
    for line, row in pairs(rows) do
      if row.entry and row.entry.id == under.entry.id then at = line end
    end
  end
  vim.api.nvim_win_set_cursor(b.win, { math.max(1, math.min(at, #lines)), 0 })
end

function M.refresh(kind)
  for tab, b in pairs(bars) do
    if not vim.api.nvim_tabpage_is_valid(tab) then
      bars[tab] = nil
    elseif b.kind == kind and tab_bar(tab) then
      render(b)
    end
  end
end

-- shown(kind): whether a sidebar of this kind is open in some tab
function M.shown(kind)
  for tab, b in pairs(bars) do
    if b.kind == kind and tab_bar(tab) then return true end
  end
  return false
end

function M.hide(tab)
  local b = tab_bar(tab)
  if not b then return end
  b.hidden = true
  pcall(vim.api.nvim_win_close, b.win, true)
  b.win = nil
end

function M.show(kind, provider, focus)
  local tab = vim.api.nvim_get_current_tabpage()
  local b = bars[tab] or { collapsed = {} }
  bars[tab] = b
  b.kind, b.provider = kind, provider
  if tab_bar(tab) then
    render(b)
    if focus then vim.api.nvim_set_current_win(b.win) end
    return
  end
  if b.hidden and not focus then return end
  b.hidden, b.rows = false, nil
  b.buf = vim.api.nvim_create_buf(false, true)
  pcall(vim.api.nvim_buf_set_name, b.buf, 'messages-sidebar://' .. kind .. '/' .. b.buf)
  vim.bo[b.buf].filetype, vim.bo[b.buf].bufhidden = 'messages-sidebar', 'wipe'
  -- win = -1: next to the whole layout, so the list and the reader keep splitting the right column
  b.win = vim.api.nvim_open_win(b.buf, focus or false, { split = 'left', win = -1, width = width })
  local wo = vim.wo[b.win]
  wo.winfixwidth, wo.number, wo.relativenumber, wo.wrap, wo.cursorline = true, false, false, false, true
  wo.signcolumn, wo.foldcolumn, wo.foldenable, wo.foldmethod, wo.foldlevel = 'yes:1', '0', true, 'manual', 0
  wo.foldtext = "v:lua.require'user.messages.sidebar'.foldtext()"
  wo.fillchars, wo.list, wo.spell, wo.statuscolumn = 'fold: ,eob: ', false, false, ''
  wo.winhighlight = 'WinBar:MessagesWinBar,WinBarNC:MessagesWinBarNC,Folded:MessagesSideHead'
  require('user.messages.keymaps').sidebar_keys(b.buf)
  render(b)
end

function M.toggle(kind, provider)
  if tab_bar() then return M.hide() end
  M.show(kind, provider, true)
end

-- entry_here(): the entry on the sidebar's cursor line; a header folds or unfolds instead
local function here()
  local b = tab_bar()
  local row = b and b.rows and b.rows[vim.api.nvim_win_get_cursor(b.win)[1]]
  return b, row
end

function M.activate()
  local b, row = here()
  if not row then return end
  if row.header then return vim.cmd('normal! za') end
  if row.entry.open then row.entry.open() end
end

function M.reload()
  local b = tab_bar()
  if b then b.provider.reload() end
end

function M.close()
  local b = tab_bar()
  if b then b.provider.close() end
end

-- a tab whose windows are all gone but the sidebar closes: quit when it's the last tab
local group = vim.api.nvim_create_augroup('user.messages.sidebar', { clear = true })
vim.api.nvim_create_autocmd('WinClosed', { group = group, callback = function()
  vim.schedule(function()
    for tab, b in pairs(bars) do
      if vim.api.nvim_tabpage_is_valid(tab) and tab_bar(tab) then
        local wins = vim.api.nvim_tabpage_list_wins(tab)
        if #wins == 1 and wins[1] == b.win then
          bars[tab] = nil
          if #vim.api.nvim_list_tabpages() > 1 then
            vim.api.nvim_set_current_tabpage(tab)
            vim.cmd.tabclose()
          else
            pcall(vim.cmd, 'quit')
          end
        end
      end
    end
  end)
end })

return M
