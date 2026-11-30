-- The lessons reader: the lessons the lesson review (config/agent/hooks/review.sh, docs/agent.md, "Lessons from a
-- session") proposed at the end of earlier sessions, in a tab of their own, laid out like mail's and Slack's:
-- the list on the left, two lines a lesson (its title; where it goes and when), and on the right the lesson under
-- the cursor as Markdown, which nvim wraps: where it goes and what that place is for, why, what it adds, the
-- quote from the session. Opened by :Lessons (user/lessons/config); its keys are in user/lessons/keymaps.
--
--   lessons.open()          the tab, with the list read from `review.sh json`
--   lessons.add(open)       the lesson under the cursor to its file (review.sh take); open: the file in a new tab,
--                           at the lesson
--   lessons.reword()        the lesson's text in a window of its own: :w adds it as it now reads, q closes
--   lessons.drop()          the lesson set aside (review.sh drop)
--   lessons.undo()          the last add or drop of this tab taken back (review.sh undo)
--   lessons.step(n)         n lessons down (up when negative)
--   lessons.focus_reader()  the cursor into the reader
--   lessons.close()         the tab closed; nvim quits when it was its only tab
-- review.sh does every change; this file keeps nothing but the tab's buffers and the keys of its decisions, for u.
local M = {}

local ns = vim.api.nvim_create_namespace('user.lessons')
local review = vim.fs.normalize(vim.fn.resolve(vim.fn.stdpath('config')) .. '/../agent/hooks/review.sh')
local list_width = 44
-- where each kind goes, in the hue of user/messages/config's names: MessagesName1..6 are red, yellow, green,
-- cyan, blue, magenta
local hue = { hook = 1, check = 2, memory = 3, skill = 4, ['claude-md'] = 5, agents = 6 }

-- the open tab: { tab, list = { buf, win }, reader = { buf, win }, lessons = { … }, decided = { key, … } }
local view

-- run(args): review.sh with args; its output, or nil after telling what went wrong
local function run(args)
  local out = vim.system(vim.list_extend({ review }, args), { text = true }):wait()
  if out.code ~= 0 then
    vim.notify('Lessons: ' .. vim.trim(out.stderr ~= '' and out.stderr or out.stdout), vim.log.levels.ERROR)
    return nil
  end
  return out.stdout
end

local function alive() return view and vim.api.nvim_tabpage_is_valid(view.tab) end

-- current(): the index of the lesson under the list's cursor, nil when there is none
local function current()
  if not alive() or #view.lessons == 0 then return nil end
  local line = vim.api.nvim_win_get_cursor(view.list.win)[1]
  return math.min(math.floor((line + 1) / 2), #view.lessons)
end

-- when(date): "today 18:29", "yesterday 09:12" or "Thu 27 Nov", from review.sh's "2026-11-27 18:29"
local function when(date)
  local y, m, d, time = (date or ''):match('^(%d+)-(%d+)-(%d+) (%d+:%d+)')
  if not y then return date or '' end
  local t = os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
  local days = math.floor((os.time({ year = tonumber(os.date('%Y')), month = tonumber(os.date('%m')),
    day = tonumber(os.date('%d')), hour = 12 }) - t) / 86400 + 0.5)
  if days == 0 then return 'today ' .. time end
  if days == 1 then return 'yesterday ' .. time end
  return os.date(y == os.date('%Y') and '%a %d %b' or '%a %d %b %Y', t)
end

local function set_lines(buf, lines)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
end

-- draw_reader(): the lesson under the cursor in the reader
local function draw_reader()
  local i = current()
  local l = i and view.lessons[i]
  if not l then
    set_lines(view.reader.buf, { '', 'Nothing waiting. q closes.' })
    vim.wo[view.reader.win].winbar = ' Lessons'
    return
  end
  local tool = l.tool == 'codex' and 'Codex' or 'Claude Code'
  local lines = { '# ' .. l.title, '', '**Goes to** ' .. l.place .. ' · `' .. l.file .. '`',
    l.meaning .. (l.kind == 'memory' and l.action == 'add' and ', in a new file' or '') .. '.', '',
    '**Why** ' .. (l.why or ''), '', '## What it adds', '' }
  vim.list_extend(lines, vim.split(l.body, '\n'))
  if l.index then vim.list_extend(lines, { '', '## And in MEMORY.md', '', l.index }) end
  if l.evidence and l.evidence ~= '' then
    vim.list_extend(lines, { '', '## From the session', '' })
    for _, s in ipairs(vim.split(l.evidence, '\n')) do table.insert(lines, '> ' .. s) end
  end
  vim.list_extend(lines, { '', '*' .. tool .. ' in ' .. vim.fn.fnamemodify(l.cwd or '', ':~') .. ', ' .. when(l.date) .. '*' })
  set_lines(view.reader.buf, lines)
  vim.wo[view.reader.win].winbar = (' Lesson %d of %d'):format(i, #view.lessons)
  vim.api.nvim_win_set_cursor(view.reader.win, { 1, 0 })
end

-- draw_list(): the list, and a bar in the sign column at the lesson under the cursor
local function draw_list()
  local buf, lines = view.list.buf, {}
  local width = list_width - 4
  for _, l in ipairs(view.lessons) do
    table.insert(lines, vim.fn.strcharpart(l.title, 0, width))
    table.insert(lines, l.place .. '  ' .. when(l.date))
  end
  if #view.lessons == 0 then table.insert(lines, 'Nothing waiting.') end
  vim.list_extend(lines, { '', 'a add · A add and open', 'cc reword, then add', 'dd drop · u undo · q close' })
  set_lines(buf, lines)
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for i, l in ipairs(view.lessons) do
    local row = 2 * i - 2
    vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { end_col = #lines[row + 1], hl_group = 'MessagesBold' })
    vim.api.nvim_buf_set_extmark(buf, ns, row + 1, 0, { end_col = #l.place, hl_group = 'MessagesName' .. (hue[l.kind] or 4) })
    vim.api.nvim_buf_set_extmark(buf, ns, row + 1, #l.place, { end_col = #lines[row + 2], hl_group = 'MessagesQuiet' })
  end
  for row = #lines - 4, #lines - 1 do
    vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { end_col = #lines[row + 1], hl_group = 'MessagesQuiet' })
  end
  vim.wo[view.list.win].winbar = (' Lessons · %d waiting'):format(#view.lessons)
end

-- the bar at the lesson under the cursor, in a namespace of its own so draw_list's clearing leaves it
local bar_ns = vim.api.nvim_create_namespace('user.lessons.bar')
local function draw_bar()
  vim.api.nvim_buf_clear_namespace(view.list.buf, bar_ns, 0, -1)
  local i = current()
  if not i then return end
  for row = 2 * i - 2, 2 * i - 1 do
    vim.api.nvim_buf_set_extmark(view.list.buf, bar_ns, row, 0, { sign_text = '▌', sign_hl_group = 'MessagesBar' })
  end
end

-- go(i): the cursor to lesson i (clamped), the reader and the bar after it
local function go(i)
  if #view.lessons > 0 then
    i = math.max(1, math.min(i, #view.lessons))
    vim.api.nvim_win_set_cursor(view.list.win, { 2 * i - 1, 0 })
  end
  draw_bar()
  draw_reader()
end

-- reload([i]): the lessons read again, the cursor on lesson i (default: where it was)
local function reload(i)
  i = i or current() or 1
  local out = run({ 'json' })
  view.lessons = out and vim.json.decode(out, { luanil = { object = true } }) or {}
  draw_list()
  go(i)
end

local function scratch(name)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = 'wipe'
  vim.api.nvim_buf_set_name(buf, name)
  return buf
end

function M.open()
  if alive() then
    vim.api.nvim_set_current_tabpage(view.tab)
    return reload()
  end
  -- a new tab, unless nvim was started with :Lessons and has nothing else open
  local first = vim.api.nvim_get_current_buf()
  if #vim.api.nvim_list_wins() > 1 or vim.api.nvim_buf_get_name(first) ~= '' or vim.bo[first].modified
      or vim.api.nvim_buf_line_count(first) > 1 then
    vim.cmd.tabnew()
  end
  local keys = require('user.lessons.keymaps')
  view = { tab = vim.api.nvim_get_current_tabpage(), decided = {}, lessons = {} }
  local list_buf, reader_buf = scratch('lessons://list'), scratch('lessons://reader')
  local empty = vim.api.nvim_get_current_buf()
  local list_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(list_win, list_buf)
  if empty ~= list_buf and vim.api.nvim_buf_is_valid(empty) then pcall(vim.api.nvim_buf_delete, empty, {}) end
  vim.cmd('rightbelow vsplit')
  local reader_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(reader_win, reader_buf)
  vim.api.nvim_set_current_win(list_win)
  vim.api.nvim_win_set_width(list_win, list_width)
  view.list, view.reader = { buf = list_buf, win = list_win }, { buf = reader_buf, win = reader_win }
  for _, win in ipairs({ list_win, reader_win }) do
    vim.wo[win].number, vim.wo[win].relativenumber, vim.wo[win].foldenable = false, false, false
    vim.wo[win].wrap, vim.wo[win].linebreak = true, true
    vim.wo[win].fillchars = 'eob: '
  end
  vim.wo[list_win].signcolumn, vim.wo[list_win].cursorline, vim.wo[list_win].winfixwidth = 'yes:1', false, true
  vim.wo[reader_win].signcolumn, vim.wo[reader_win].breakindent, vim.wo[reader_win].conceallevel = 'no', true, 2
  vim.bo[reader_buf].filetype = 'markdown'
  keys.list_keys(list_buf)
  keys.keys(reader_buf)
  vim.api.nvim_create_autocmd('CursorMoved', { buffer = list_buf, callback = function()
    -- the cursor stays on a lesson's first line, so a click or G lands on a lesson
    local i = current()
    if i and vim.api.nvim_win_get_cursor(list_win)[1] ~= 2 * i - 1 then return go(i) end
    draw_bar()
    draw_reader()
  end })
  reload(1)
end

-- decide(args, i): runs review.sh args for lesson i, remembers its key for u, reads the list again
local function decide(args, i)
  local out = run(args)
  if not out then return nil end
  table.insert(view.decided, view.lessons[i].key)
  reload(i)
  return out
end

function M.add(open)
  local i = current()
  if not i then return end
  local out = decide({ 'take', view.lessons[i].key }, i)
  if out and open then
    local line, file = vim.trim(out):match('^(%d+) (.+)$')
    vim.cmd('tabedit +' .. line .. ' ' .. vim.fn.fnameescape(file))
  end
end

function M.drop()
  local i = current()
  if i then decide({ 'drop', view.lessons[i].key }, i) end
end

function M.undo()
  local key = table.remove(view.decided)
  if not key then return vim.notify('Lessons: nothing to undo', vim.log.levels.INFO) end
  if not run({ 'undo', key }) then return table.insert(view.decided, key) end
  view.lessons = vim.json.decode(run({ 'json' }) or '[]', { luanil = { object = true } })
  draw_list()
  for j, l in ipairs(view.lessons) do if l.key == key then return go(j) end end
  go(1)
end

function M.reword()
  local i = current()
  if not i then return end
  local l = view.lessons[i]
  local buf = scratch('lessons://reword/' .. l.key)
  vim.bo[buf].buftype = 'acwrite'
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(l.text, '\n'))
  vim.bo[buf].modified = false
  vim.bo[buf].filetype = 'markdown'
  vim.cmd('botright split')
  vim.api.nvim_win_set_buf(0, buf)
  vim.wo.winbar = ' Reword: :w adds it as it reads now · q closes without adding'
  require('user.lessons.keymaps').reword_keys(buf)
  vim.api.nvim_create_autocmd('BufWriteCmd', { buffer = buf, callback = function()
    local tmp = vim.fn.tempname()
    vim.fn.writefile(vim.api.nvim_buf_get_lines(buf, 0, -1, false), tmp)
    -- the lesson may have moved in the list since: find it again by its key
    local at
    for j, x in ipairs(view.lessons) do if x.key == l.key then at = j end end
    if at and decide({ 'take', l.key, tmp }, at) then
      vim.bo[buf].modified = false
      -- closed after the write is over: wiping a buffer inside its own BufWriteCmd leaves an empty window
      vim.schedule(function()
        if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
        if alive() then vim.api.nvim_set_current_win(view.list.win) end
      end)
    end
    os.remove(tmp)
  end })
end

function M.step(n)
  local i = current()
  if i then go(i + n) end
end

function M.focus_reader()
  if alive() then vim.api.nvim_set_current_win(view.reader.win) end
end

function M.close()
  if not alive() then return end
  if #vim.api.nvim_list_tabpages() == 1 then return vim.cmd('quitall') end
  local tab = view.tab
  view = nil
  vim.cmd.tabclose(vim.api.nvim_tabpage_get_number(tab))
end

return M
