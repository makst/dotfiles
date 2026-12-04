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
--                          sections()  { { name, note, key, orders, entries = { { id, text, badge, mentions,
--                                      unread, current, open, stay, hot } } } }: note a dim line under the header
--                                      (loading…), badge the count as text, mentions true to colour it as a
--                                      mention, hot a second count after it in the mentions' colour (Waiting's
--                                      over 3 days), unread true to make the entry bold, current true for the list
--                                      on the right, open() what Enter does (it opens the list in the right
--                                      window); stay true for an entry that is a switch (the filters): open()
--                                      changes the list on the right without opening another, and the focus
--                                      stays in the sidebar, on the entry, so several can be flipped in a row
--                                      (the provider draws the switch's state in its text). key and orders make a section a list you can order and
--                                      search: key is a stable id of the section (it doesn't change with its
--                                      name; give the account or workspace in it), orders the names of its
--                                      orders, the first the default. The sidebar then writes a dim line under
--                                      the header, `by most unread` and `by most unread · /ji` while narrowed,
--                                      and `nothing matches /ji` when nothing is left; the provider orders and
--                                      narrows its entries itself (it knows the whole list), reading what to do
--                                      from sidebar.view(kind, key, orders) in sections(). A section without
--                                      them is drawn as before.
--                          reload()    what R does: asks for the counts again
--                          close()     what q does: closes the tab (the tool's own close of its list)
--   sidebar.toggle(kind, provider)   ,e: shows it and moves into it, or hides it (and stays hidden in this tab)
--   sidebar.refresh(kind)            draws it again, in every tab that has one of this kind: the list on the
--                                    right changed, or counts came
--   sidebar.shown(kind)              whether one is open, so the tool needn't ask for counts nobody sees
--   sidebar.hide([tab])              closes it (the tab's list closing calls this, so q closes the tab)
--   sidebar.activate() / sidebar.reload() / sidebar.close()
--                        what Enter, R and q do in the sidebar buffer (user/messages/keymaps calls them)
--   sidebar.cycle_order() / sidebar.search()
--                        what o and g/ do: on a section with orders (any of its lines), the next order, or ask
--                        for text that narrows it; on another section, only a notice
--   sidebar.view(kind, key, orders)   { order, search } of a section: the order's name (the default when none
--                        was chosen or the name isn't in orders any more) and the search text ('' for none)
--   Pure helpers both tools share (checks/nvim.lua calls them):
--   sidebar.next_order(orders, name)  the order after name, wrapping; the default's next for an unknown name
--   sidebar.matches(text, query)      whether text holds query, ignoring case unless query has a capital
--   sidebar.narrow(list, query, text_of)  the entries whose text_of(entry) matches, in the order given
--   sidebar.by(key_of, descending) / sidebar.sort(list, comparators)   a comparator of one key (nil on a tie)
--                        and a stable sort by a list of them (ties keep the order the list had)
-- What is kept: the order of each section, per tool kind and section key, shared by every tab, in one small
-- JSON file, `<stdpath state>/messages/sidebar.json`, { [kind] = { [key] = order name } }, written when o
-- changes an order and read at first use; a missing or broken file means every default. The search text is
-- kept in memory only: it stays through refreshes, opening entries and hiding the sidebar, not across a restart.
-- Section headers are written in capitals, a blank line above each but the first; counts are bold text lined up
-- on the right, a mention's in the warning colour. Folds are manual (za, zc, zo, zM, zR as anywhere): a
-- section's folded state is read before the buffer is drawn again and put back after, so counts arriving don't
-- open it. A tab whose last other window closes closes with the sidebar. Its filetype is messages-sidebar
-- (lualine.lua gives it the same status line as the lists).
local M = {}

local ns = vim.api.nvim_create_namespace('user.messages.sidebar')
local bar_ns = vim.api.nvim_create_namespace('user.messages.sidebar.current')
local width = 30

-- bars[tab] = { kind, provider, buf, win, hidden, rows, collapsed }: the tab's sidebar. rows[line] is what each
-- line is: { header = name, section }, { entry = entry, section } or { section } (a note); collapsed[name] is
-- true for a section folded.
local bars = {}

-- orders_kept[kind][key] = order name, read from state_file() at first use; searches[kind .. '\0' .. key] = text
local orders_kept
local searches = {}

local function state_file() return vim.fn.stdpath('state') .. '/messages/sidebar.json' end

-- kept(): the orders kept on disk; empty when the file is missing or isn't { kind = { key = name } }
local function kept()
  if orders_kept then return orders_kept end
  orders_kept = {}
  local f = io.open(state_file())
  local text = f and f:read('*a')
  if f then f:close() end
  local ok, data = pcall(vim.json.decode, text or '')
  if ok and type(data) == 'table' then
    for kind, by_key in pairs(data) do
      if type(by_key) == 'table' then
        orders_kept[kind] = {}
        for key, name in pairs(by_key) do
          if type(name) == 'string' then orders_kept[kind][key] = name end
        end
      end
    end
  end
  return orders_kept
end

-- keep(): writes the orders to the file (through a temporary one, so a crash leaves the old file)
local function keep()
  local file = state_file()
  local ok = pcall(function()
    vim.fn.mkdir(vim.fn.fnamemodify(file, ':h'), 'p')
    vim.fn.writefile({ vim.json.encode(kept()) }, file .. '.tmp')
    vim.uv.fs_rename(file .. '.tmp', file)
  end)
  if not ok then vim.notify('Could not write ' .. file, vim.log.levels.WARN) end
end

-- next_order(orders, name): the order after name in orders, wrapping; an unknown name counts as the default
-- (the first), so its next is the second
function M.next_order(orders, name)
  local at = 1
  for i, o in ipairs(orders) do
    if o == name then at = i end
  end
  return orders[at % #orders + 1]
end

-- matches(text, query): whether text holds query; case doesn't matter unless query has a capital (smart case)
function M.matches(text, query)
  if query == nil or query == '' then return true end
  if query:find('%u') then return (text or ''):find(query, 1, true) ~= nil end
  return (text or ''):lower():find(query, 1, true) ~= nil
end

-- narrow(list, query, text_of): the items of list whose text_of(item) matches query, in the order they had
function M.narrow(list, query, text_of)
  local out = {}
  for _, x in ipairs(list) do
    if M.matches(text_of(x), query) then table.insert(out, x) end
  end
  return out
end

-- by(key_of[, descending]): a comparator for sort: true when a's key comes first, false when b's does, nil on a tie
function M.by(key_of, descending)
  return function(a, b)
    local ka, kb = key_of(a), key_of(b)
    if ka == kb then return nil end
    if descending then return ka > kb end
    return ka < kb
  end
end

-- sort(list, comparators): a new list ordered by the first comparator that tells two items apart; items none
-- tells apart keep the order they had in list
function M.sort(list, comparators)
  local wrapped = {}
  for i, x in ipairs(list) do wrapped[i] = { x = x, i = i } end
  table.sort(wrapped, function(a, b)
    for _, cmp in ipairs(comparators) do
      local first = cmp(a.x, b.x)
      if first ~= nil then return first end
    end
    return a.i < b.i
  end)
  return vim.tbl_map(function(w) return w.x end, wrapped)
end

-- view(kind, key, orders): the order and search of the section key of the tool kind (see the top comment)
function M.view(kind, key, orders)
  local name = (kept()[kind] or {})[key]
  local order = orders and orders[1]
  for _, o in ipairs(orders or {}) do
    if o == name then order = o end
  end
  return { order = order, search = searches[kind .. '\0' .. key] or '' }
end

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

-- render(b[, to_header]): writes the sidebar's lines, its extmarks and its folds; to_header: when the entry under
-- the cursor is no longer listed (a new order or search), the cursor goes to its section's header
local function render(b, to_header)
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
    rows[#lines] = { header = section.name, section = section }
    local first = #lines
    local v = section.orders and section.key and M.view(b.kind, section.key, section.orders)
    local function note(text)
      table.insert(lines, '  ' .. fit(text, width - 4))
      rows[#lines] = { section = section }
      table.insert(marks, { #lines - 1, 'note' })
    end
    if v then note('by ' .. v.order .. (v.search ~= '' and (' · /' .. v.search) or '')) end
    if section.note then note(section.note) end
    if v and v.search ~= '' and not section.note and #(section.entries or {}) == 0 then
      note('nothing matches /' .. v.search)
    end
    for _, e in ipairs(section.entries or {}) do
      local badge = e.badge and (e.badge .. ' ') or ''
      local hot = e.hot and (e.hot .. ' ') or ''
      -- the sign column takes 2 of the width, the indent 2, the badge and a space after the text
      local room = width - 2 - 2 - (badge ~= '' and vim.fn.strdisplaywidth(badge) + 1 or 0) -
          (hot ~= '' and vim.fn.strdisplaywidth(hot) or 0)
      table.insert(lines, '  ' .. fit(e.text, room))
      rows[#lines] = { entry = e, section = section }
      table.insert(marks, { #lines - 1, 'entry', e, badge, hot })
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
      if m[4] ~= '' or m[5] ~= '' then
        local chunks = { { m[4], e.mentions and 'MessagesBadgeMention' or 'MessagesBadge' } }
        if m[5] ~= '' then table.insert(chunks, { m[5], 'MessagesBadgeMention' }) end
        vim.api.nvim_buf_set_extmark(b.buf, ns, l, 0, { virt_text = chunks, virt_text_pos = 'right_align' })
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
    local found = false
    for line, row in pairs(rows) do
      if row.entry and row.entry.id == under.entry.id then at, found = line, true end
    end
    if not found and to_header then
      for line, row in pairs(rows) do
        if row.header == under.section.name then at = line end
      end
    end
  elseif under and to_header and not under.header then
    -- on a section's note line (it may have moved or gone): the header
    for line, row in pairs(rows) do
      if row.header == under.section.name then at = line end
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
  if row.entry and row.entry.open then
    row.entry.open()
    -- a switch keeps the focus here, whatever open() did with the windows
    if row.entry.stay and b.win and vim.api.nvim_win_is_valid(b.win) then vim.api.nvim_set_current_win(b.win) end
  end
end

-- redraw(b): the sidebar b drawn again with the cursor kept on its entry (else its section's header), and
-- every other sidebar of the same kind drawn again too: o and g/ change what the section shows everywhere
local function redraw(b)
  render(b, true)
  for tab, other in pairs(bars) do
    if other ~= b and other.kind == b.kind and tab_bar(tab) then render(other) end
  end
end

-- orderable(what): the sidebar and section under the cursor when the section has orders and a key; else a
-- notice (what is 'order' or 'search') and nil
local function orderable(what)
  local b, row = here()
  local section = row and row.section
  if not section then return end
  if not (section.orders and section.key) then
    vim.notify(section.name .. (what == 'order' and ' has no orders' or " can't be searched"), vim.log.levels.INFO)
    return
  end
  return b, section
end

-- cycle_order(): o: the section under the cursor in its next order, kept for the next nvim
function M.cycle_order()
  local b, section = orderable('order')
  if not b then return end
  local v = M.view(b.kind, section.key, section.orders)
  kept()[b.kind] = kept()[b.kind] or {}
  kept()[b.kind][section.key] = M.next_order(section.orders, v.order)
  keep()
  redraw(b)
end

-- search(): g/: asks for text that narrows the section under the cursor, drawn again at each key typed; Enter
-- keeps it (an empty text clears it), Esc puts the previous one back
function M.search()
  local b, section = orderable('search')
  if not b then return end
  local id = b.kind .. '\0' .. section.key
  local before = searches[id]
  local function apply(text)
    searches[id] = text ~= '' and text or nil
    if b.win and vim.api.nvim_win_is_valid(b.win) then
      render(b, true)
      vim.cmd.redraw()
    end
  end
  local cancelled = '\1'
  local group = vim.api.nvim_create_augroup('user.messages.sidebar.search', { clear = true })
  vim.api.nvim_create_autocmd('CmdlineChanged', { group = group, callback = function()
    if vim.fn.getcmdtype() == '@' then pcall(apply, vim.fn.getcmdline()) end
  end })
  local ok, text = pcall(vim.fn.input, { prompt = '/' .. section.name .. ': ', default = before or '', cancelreturn = cancelled })
  vim.api.nvim_clear_autocmds({ group = group })
  if not ok or text == cancelled then text = before or '' end
  apply(text)
  redraw(b)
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
