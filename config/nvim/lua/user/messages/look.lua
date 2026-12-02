-- How a message looks in mail's and Slack's lists and readers: an avatar of initials before each sender, day
-- lines in a list, a bar at the message under the cursor, a status line and a winbar that shows which window has
-- the focus. Used by user/slack/chat and user/himalaya/mail; the colours are in user/messages/config. It only
-- adds extmarks and window options: the buffers' text and the row of each message are the caller's. The
-- extmarks go in the caller's namespace (so its own clearing of the buffer clears them); the bar has its own.
-- The sidebar of views and unread conversations is user/messages/sidebar.
--
--   look.initials(name)  "AL" for "Ada Lindqvist", "ada.lindqvist@example.com" and "Ada"'s first two letters
--   look.name(buf, ns, line, col, name, name_end[, quiet])
--                        the name from col to name_end (columns of the 0-based line) in its hue, without initials
--   look.day(t)          the day of the unix time t as a list writes it: Today, Yesterday, Thu 27 Nov; another
--                        year's without the weekday, 4 Feb 2025, so every day fits the 11 columns look.head gives
--   look.short(name)     a person's name as a list shows it, the last word cut to its initial: "Penelope C.",
--                        "M. Reza N." (only the first word and the initial when that is over 16 columns:
--                        "Patricia G."); a handle as a name, "justyna.kalebasiak" "Justyna K.", "sean" "Sean";
--                        a name that isn't a person's (@here, #channel, an address) as it is
--   look.when(t[, full]) the unix time t in local time: 14:02; full, the day too: Thu 27 Nov 14:02, with the year
--                        when it isn't this one; '' for nil
--   look.dated(stamps[, n])
--                        true when a list's rows (stamps[i] the unix time of row i, n rows, default the number
--                        of stamps) mostly have a day to themselves: the day then goes in the row (look.head)
--                        and look.days is not called
--   look.head(time, day[, marks])
--                        the first columns of a list row and the byte column where its day/time text starts:
--                        undated (day nil): the 4-column gutter (marks, 3 characters, then a space) and the
--                        time ending at column 9; dated: the day (or '' where the row above has it) then the
--                        time, with the marks and a space before them when marks is given (mail), none
--                        otherwise (Slack). Ends with two spaces
--   look.hue(name)       1 to 6, the same one for the same name everywhere (MessagesAvatar<n>, MessagesName<n>)
--   look.avatar(buf, ns, line, col, name[, name_end[, quiet[, mark]]])
--                        the initials before col of the 0-based line, drawn inline in the name's hue (coloured
--                        text, no block); name_end (a column) also colours the name from col to there in that
--                        hue; quiet: both in MessagesQuiet instead (a bot, which rarely needs you); mark: one
--                        column drawn in place of the initials (Slack's  for an app it can't name)
--   look.days(buf, ns, stamps[, opts])
--                        a bold line "Today", "Yesterday" or "Thu 27 Nov" with a rule to the window's edge
--                        above the first line of each day, and a blank line above it but the first,
--                        stamps[line] (1-based) being the unix time of the message on that line; the buffer's
--                        lines stay as they are. opts.spans: only when the stamps cover several days
--   look.window(win, kind, info)
--                        makes the window one of messages: kind 'list' or 'reader'; its status line (lualine's
--                        sections for the filetypes slack, himalaya, markdown.slack and markdown.himalaya, set
--                        in lualine.lua: mode, info.title(), ;? keys, then ok, refreshing or the last error),
--                        its winbar in the accent while focused and dim otherwise, a bar in the sign column at the message under
--                        the cursor (info.span(line) gives the message's first and last line, nil for none;
--                        the line itself without it). info.key names the account whose errors it shows,
--                        info.busy() says a call is running. Call it again after the rows change.
--   look.paint(buf)      draws the bar again in the windows of buf, after the cursor was moved from outside
--   look.failed(key[, message])
--                        the last call of that account failed with message, or (without) worked; key ..
--                        ':sync' is the account's syncing (mail's neverest), shown when its calls are fine
--   look.redraw()        the status line again, after a busy state changed
-- A window is let go (its options reset) when another buffer comes into it or it closes. The readers' filetype
-- is markdown.slack or markdown.himalaya: the second part for lualine; both readers draw their own text
-- (user/slack/chat, user/himalaya/mail) and stop markdown's highlighting.
local M = {}

local bar_ns = vim.api.nvim_create_namespace('user.messages.bar')
local hues = 6

-- windows[win] = { buf, kind, info }; failures[key] = the message of the last failed call
local windows, failures = {}, {}

function M.initials(name)
  name = (name or ''):gsub('<.*$', ''):gsub('@.*$', '')
  local words = {}
  for word in name:gmatch('[%w\128-\255]+') do table.insert(words, word) end
  if #words == 0 then return '··' end
  local function first(word, n) return vim.fn.toupper(vim.fn.strcharpart(word, 0, n)) end
  if #words == 1 then return first(words[1], 2) end
  return first(words[1], 1) .. first(words[#words], 1)
end

function M.hue(name)
  local sum = 0
  for byte in (vim.trim(name or ''):lower()):gmatch('.') do sum = (sum * 31 + byte:byte()) % 1000003 end
  return sum % hues + 1
end

function M.name(buf, ns, line, col, name, name_end, quiet)
  if not (name_end and name_end > col) then return end
  vim.api.nvim_buf_set_extmark(buf, ns, line, col, { end_col = name_end,
    hl_group = quiet and 'MessagesQuiet' or 'MessagesName' .. M.hue(name), priority = 150, strict = false })
end

function M.avatar(buf, ns, line, col, name, name_end, quiet, mark)
  vim.api.nvim_buf_set_extmark(buf, ns, line, col, { virt_text = { { mark and (mark .. '  ') or (M.initials(name) .. ' '),
    quiet and 'MessagesQuiet' or 'MessagesAvatar' .. M.hue(name) } }, virt_text_pos = 'inline', strict = false })
  M.name(buf, ns, line, col, name, name_end, quiet)
end

-- day(t): Today, Yesterday, else the weekday and day (Thu 27 Nov); another year's day and year without the
-- weekday (4 Feb 2025), at most 11 columns
function M.day(t)
  local day, today = os.date('%Y-%m-%d', t), os.time()
  if day == os.date('%Y-%m-%d', today) then return 'Today' end
  if day == os.date('%Y-%m-%d', today - 86400) then return 'Yesterday' end
  if os.date('%Y', t) ~= os.date('%Y', today) then return tonumber(os.date('%d', t)) .. os.date(' %b %Y', t) end
  return os.date('%a ', t) .. tonumber(os.date('%d', t)) .. os.date(' %b', t)
end

function M.short(name)
  name = vim.trim(name or '')
  if name:match('^[@#]') then return name end
  if name:match('^[%l%d][%l%d._-]*$') then
    local parts = vim.tbl_filter(function(w) return w ~= '' end, vim.split(name, '[._-]'))
    for i, w in ipairs(parts) do parts[i] = vim.fn.toupper(w:sub(1, 1)) .. w:sub(2) end
    name = table.concat(parts, ' ')
  end
  local words = vim.split(name, '%s+')
  if #words < 2 then return name end
  local last = vim.fn.strcharpart(words[#words], 0, 1) .. '.'
  local all = table.concat(vim.list_slice(words, 1, #words - 1), ' ') .. ' ' .. last
  return vim.fn.strdisplaywidth(all) <= 16 and all or (words[1] .. ' ' .. last)
end

function M.when(t, full)
  if not t then return '' end
  if not full then return os.date('%H:%M', t) end
  local year = os.date('%Y', t) == os.date('%Y') and '' or ' %Y'
  return os.date('%a ', t) .. tonumber(os.date('%d', t)) .. os.date(' %b' .. year .. ' %H:%M', t)
end

function M.dated(stamps, n)
  local seen, days, rows = {}, 0, 0
  for _, t in pairs(stamps) do
    rows = rows + 1
    local day = os.date('%Y-%m-%d', t)
    if not seen[day] then seen[day], days = true, days + 1 end
  end
  return days * 2 > (n or rows)
end

function M.head(time, day, marks)
  if not day then
    marks = marks or '   '
    return marks .. string.format(' %5s  ', time), #marks + 1
  end
  local gutter = marks and marks .. ' ' or ''
  return gutter .. string.format('%11s %5s  ', day, time), #gutter
end

function M.days(buf, ns, stamps, opts)
  local lines = vim.tbl_keys(stamps)
  table.sort(lines)
  local days, last = {}, nil
  for _, l in ipairs(lines) do
    local day = os.date('%Y-%m-%d', stamps[l])
    if day ~= last then table.insert(days, l) end
    last = day
  end
  if opts and opts.spans and #days <= 1 then return end
  -- the rule runs past any window's edge; a virtual line is cut there
  local rule = ' ' .. string.rep('─', 400)
  for i, l in ipairs(days) do
    local lines = { { { M.day(stamps[l]), 'MessagesDay' }, { rule, 'MessagesDayRule' } } }
    if i > 1 then table.insert(lines, 1, { { '' } }) end
    vim.api.nvim_buf_set_extmark(buf, ns, l - 1, 0, { virt_lines = lines, virt_lines_above = true, strict = false })
  end
end

-- paint_bar(win): the bar in the sign column at the message under the window's cursor
local function paint_bar(win)
  local w = windows[win]
  if not (w and vim.api.nvim_win_is_valid(win) and vim.api.nvim_buf_is_valid(w.buf)) then return end
  -- a day line above the first row only shows with a filler line at the top of the window; without one (a
  -- list with the day in its rows) the filler would be drawn as a row of -
  local above = w.kind == 'list' and #vim.api.nvim_buf_get_extmarks(w.buf, -1, { 0, 0 }, { 0, 0 },
    { details = true, type = 'virt_lines' }) > 0
  if above then
    vim.api.nvim_win_call(win, function()
      local view = vim.fn.winsaveview()
      if view.topline == 1 and view.topfill == 0 then vim.fn.winrestview({ topfill = 1 }) end
    end)
  end
  vim.api.nvim_buf_clear_namespace(w.buf, bar_ns, 0, -1)
  local line = vim.api.nvim_win_get_cursor(win)[1]
  local first, last = line, line
  if w.info.span then first, last = w.info.span(line) end
  if not first then return end
  for l = first, math.min(last or first, vim.api.nvim_buf_line_count(w.buf)) do
    vim.api.nvim_buf_set_extmark(w.buf, bar_ns, l - 1, 0, { sign_text = '▎', sign_hl_group = 'MessagesBar', strict = false })
  end
end

-- release(win): the window goes back to what any window is
local function release(win)
  windows[win] = nil
  if not vim.api.nvim_win_is_valid(win) then return end
  vim.wo[win].winbar, vim.wo[win].winhighlight, vim.wo[win].signcolumn = '', '', 'auto'
end

-- the status line: lualine draws every window's (it rewrites the option each time), so these are its sections for
-- the filetypes of mail's and Slack's lists, readers and sidebar (slack, himalaya, messages-sidebar;
-- markdown.slack, markdown.himalaya),
-- which lualine.lua lists as an extension. Each is drawn inside the window it is for.
local function entry() return windows[vim.api.nvim_get_current_win()] end

local function title()
  local w = entry()
  return w and w.info.title and w.info.title() or ''
end

-- state(): the call's state, ● ok, refreshing… or the last error, and the group that colours it
local function state()
  local w = entry()
  if not w then return '' end
  if w.info.busy and w.info.busy() then return 'refreshing…' end
  local err = w.info.key and (failures[w.info.key] or failures[w.info.key .. ':sync'])
  if err then return (vim.fn.strcharpart(err, 0, 80):gsub('%s+', ' ')) end
  return '● ok'
end

local function state_colour()
  local text = state()
  return text == '● ok' and 'MessagesStatusOk' or text == 'refreshing…' and 'MessagesStatusBusy' or 'MessagesStatusErr'
end

local keys = function() return ';? keys' end
M.lualine = {
  filetypes = { 'slack', 'himalaya', 'messages-sidebar' },
  sections = { lualine_a = { { 'mode', color = { gui = 'bold' } } }, lualine_b = { title }, lualine_c = { keys },
    lualine_z = { { state, color = state_colour } } },
  inactive_sections = { lualine_b = { title }, lualine_z = { { state, color = state_colour } } },
}

function M.window(win, kind, info)
  local buf = vim.api.nvim_win_get_buf(win)
  windows[win] = { buf = buf, kind = kind, info = info }
  -- the focused window's bar is WinBar, the others' WinBarNC: nvim switches them as the focus moves
  vim.wo[win].winhighlight = 'WinBar:MessagesWinBar,WinBarNC:MessagesWinBarNC'
  vim.wo[win].signcolumn = 'yes:1'
  paint_bar(win)
end

function M.paint(buf)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do paint_bar(win) end
end

function M.failed(key, message)
  failures[key] = message
  M.redraw()
end

function M.redraw() vim.cmd.redrawstatus({ mods = { silent = true } }) end

local group = vim.api.nvim_create_augroup('user.messages', { clear = true })
vim.api.nvim_create_autocmd('CursorMoved', { group = group, callback = function()
  local win = vim.api.nvim_get_current_win()
  if windows[win] then paint_bar(win) end
end })
vim.api.nvim_create_autocmd('BufWinEnter', { group = group, callback = function(args)
  local win = vim.api.nvim_get_current_win()
  if windows[win] and windows[win].buf ~= args.buf then release(win) end
end })
vim.api.nvim_create_autocmd('WinClosed', { group = group, callback = function(args) windows[tonumber(args.match)] = nil end })

return M
