-- Mail in nvim over the himalaya CLI (docs/himalaya.md): a list of a mailbox, a message to read below it and a
-- buffer to write in, all three from `himalaya --json`, so whatever accounts config/himalaya/config.toml and
-- ~/.himalayarc set up (Gmail and Posteo over IMAP and SMTP here) are what nvim shows. Each list belongs to one
-- account and everything done from it (reading, writing, moving) goes through that account (`-a`). Used by user/himalaya/keymaps (the
-- keys, which call the M. functions below) and user/himalaya/config (:Mail). Relies on `himalaya` 3 on PATH and
-- the JSON its commands print; textutil (macOS) turns an HTML-only message into text, the rest is plain Lua.
--
-- Nothing is kept between sessions: each list asks himalaya again (R), and an action reloads the list it came
-- from. Writing is a buffer of headers and a body; :w asks whether to send it or save it to the drafts, and
-- himalaya builds the message (encoding, threading headers, the answered flag, a forward's attachments).
local M = {}

local ns = vim.api.nvim_create_namespace('user.himalaya')

-- lists[buf] = { account, mailbox, page, query, envelopes, reader }: a list buffer's state; reader is its reader
-- readers[buf] = { list, id, html }: a reader buffer's state, list being the list it was opened from
-- writes[buf] = { kind, account, mailbox, id, list }: a write buffer's state, kind being compose, reply or forward
local lists, readers, writes = {}, {}, {}

-- run(account, args, on_done[, opts]): runs `himalaya --json [-a <account>] <args>` without blocking nvim and calls on_done(data) with its
-- decoded output. A failure is shown and on_done isn't called; exit 3 (some messages failed, the rest done) shows
-- the errors and calls it. opts.quiet leaves out the "himalaya …" message while it runs; opts.on_fail is called
-- after a failure is shown.
local function run(account, args, on_done, opts)
  if vim.fn.executable('himalaya') == 0 then
    vim.notify('himalaya is not installed: brew bundle (Brewfile)', vim.log.levels.ERROR)
    return
  end
  if not (opts and opts.quiet) then vim.api.nvim_echo({ { 'himalaya ' .. args[1] .. ' ' .. (args[2] or '') .. '…' } }, false, {}) end
  local cmd = account and { 'himalaya', '--json', '-a', account } or { 'himalaya', '--json' }
  vim.system(vim.list_extend(cmd, args), { text = true }, function(res)
    vim.schedule(function()
      local ok, data = pcall(vim.json.decode, res.stdout ~= '' and res.stdout or 'null',
        { luanil = { object = true, array = true } })
      if not ok then data = nil end
      if res.code ~= 0 and res.code ~= 3 then
        local msg = type(data) == 'table' and data.error or vim.trim(res.stderr or '')
        vim.notify('himalaya' .. (account and ' (' .. account .. ')' or '') .. ': ' ..
          (msg ~= '' and msg or ('exit ' .. res.code)), vim.log.levels.ERROR)
        if opts and opts.on_fail then opts.on_fail() end
        return
      end
      if type(data) == 'table' and data.errors and #data.errors > 0 then
        local msgs = vim.tbl_map(function(e) return type(e) == 'table' and (e.error or vim.inspect(e)) or tostring(e) end, data.errors)
        vim.notify('himalaya: ' .. table.concat(msgs, '\n'), vim.log.levels.WARN)
      end
      vim.api.nvim_echo({ { '' } }, false, {})
      on_done(data or {})
    end)
  end)
end

-- fit(text, width): text on one line, cut with … or padded with spaces to width columns (emoji take two)
local function fit(text, width)
  text = (text or ''):gsub('[\r\n\t]', ' ')
  if vim.fn.strdisplaywidth(text) > width then
    while vim.fn.strdisplaywidth(text) > width - 1 do
      text = vim.fn.strcharpart(text, 0, vim.fn.strchars(text) - 1)
    end
    text = text .. '…'
  end
  return text .. string.rep(' ', width - vim.fn.strdisplaywidth(text))
end

-- when(iso[, full]): himalaya's date (2026-11-26T10:00:00Z or with an offset) in local time: the time today,
-- else the day; full, both
local function when(iso, full)
  local y, mo, d, h, mi, s, rest = (iso or ''):match('^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)(.*)$')
  if not y then return iso or '' end
  local sign, oh, om = rest:match('([+-])(%d%d):?(%d%d)')
  local offset = sign and (sign == '-' and -1 or 1) * (tonumber(oh) * 3600 + tonumber(om) * 60) or 0
  local now = os.time()
  local local_offset = now - os.time(os.date('!*t', now))
  local t = os.time({ year = y, month = mo, day = d, hour = h, min = mi, sec = s }) + local_offset - offset
  if full then return os.date('%a %Y-%m-%d %H:%M', t) end
  return os.date(os.date('%Y-%m-%d', t) == os.date('%Y-%m-%d') and '%H:%M' or '%Y-%m-%d', t)
end

-- address(a): one address as it goes in a header, the name quoted where it holds a , ; " < > or @
local function address(a)
  if not a.name or a.name == '' then return a.email end
  local name = a.name:find('[,;"<>@]') and ('"' .. a.name:gsub('"', '\\"') .. '"') or a.name
  return name .. ' <' .. a.email .. '>'
end

local function addresses(list) return table.concat(vim.tbl_map(address, list or {}), ', ') end

-- split_addresses(text): the addresses of a To/Cc/Bcc line, split on commas outside quotes
local function split_addresses(text)
  local out, cur, quoted = {}, '', false
  for ch in text:gmatch('.') do
    if ch == '"' then quoted = not quoted end
    if ch == ',' and not quoted then
      table.insert(out, vim.trim(cur)); cur = ''
    else
      cur = cur .. ch
    end
  end
  table.insert(out, vim.trim(cur))
  return vim.tbl_filter(function(a) return a ~= '' end, out)
end

local function has_flag(env, flag)
  for _, f in ipairs(env.flags or {}) do
    if f.iana == flag then return true end
  end
  return false
end

-- render(buf): writes a list buffer's envelopes, one line each: N unread, * flagged, @ attachment, the date, the
-- sender (the recipient in the sent and drafts mailboxes isn't known here, so always the sender) and the subject
local function render(buf)
  local state = lists[buf]
  local lines, from_ends = {}, {}
  for _, env in ipairs(state.envelopes) do
    local marks = (has_flag(env, 'seen') and ' ' or 'N') .. (has_flag(env, 'flagged') and '*' or ' ') ..
        (env.hasAttachment and '@' or ' ')
    local from = fit(env.from and env.from[1] and (env.from[1].name or env.from[1].email) or '', 24)
    local head = string.format('%s %10s  %s', marks, when(env.date), from)
    table.insert(from_ends, #head)
    table.insert(lines, head .. '  ' .. (env.subject or ''):gsub('[\r\n]', ' '))
  end
  if #lines == 0 then lines = { state.query and 'No message matches ' .. state.query or 'No messages' } end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for i, env in ipairs(state.envelopes) do
    -- the columns: marks 0-3, the date 4-14, the sender from 16
    vim.api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { end_col = 3, hl_group = 'MailMarks' })
    vim.api.nvim_buf_set_extmark(buf, ns, i - 1, 4, { end_col = 14, hl_group = 'MailDate' })
    vim.api.nvim_buf_set_extmark(buf, ns, i - 1, 16, { end_col = from_ends[i], hl_group = 'MailFrom' })
    if not has_flag(env, 'seen') then
      vim.api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { end_col = #lines[i], hl_group = 'MailUnread', priority = 200 })
    end
  end
  local bar = string.format(' %s: %s  page %d  %d of %s%s', state.account, state.mailbox, state.page, #state.envelopes,
    state.total or '?', state.query and ('  matching ' .. state.query) or '')
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do vim.wo[win].winbar = bar end
end

-- reload(buf[, page]): asks himalaya for the list buffer's mailbox again (its search when it has one), keeping
-- the cursor's line
function M.reload(buf, page)
  buf = buf or vim.api.nvim_get_current_buf()
  local state = lists[buf]
  if not state then return end
  state.page = page or state.page
  local args = state.query and { 'envelope', 'search', '--sort', 'newest-first' } or { 'envelope', 'list' }
  vim.list_extend(args, { '-m', state.mailbox, '--page', tostring(state.page) })
  if state.query then table.insert(args, state.query) end
  run(state.account, args, function(data)
    if not vim.api.nvim_buf_is_valid(buf) then return end
    state.envelopes = data.envelopes or {}
    state.total = data.total
    render(buf)
  end)
end

-- command(args): :Mail's arguments, [<account>] [<mailbox>]: the account when the first one names one, the
-- mailbox (which may hold spaces, "[Gmail]/Sent Mail") the rest
function M.command(args)
  M.accounts(function(names)
    local account
    if args[1] and vim.tbl_contains(names, args[1]) then account = table.remove(args, 1) end
    M.open(account or names[1], table.concat(args, ' '))
  end)
end

-- accounts(on_done): calls on_done(names) with the accounts that have a backend set up on this Mac, the default
-- first; asked once per nvim. An account in the shared config without this Mac's logins has none and is left out.
local account_names
function M.accounts(on_done)
  if account_names then return on_done(account_names) end
  run(nil, { 'account', 'list' }, function(data)
    local names = {}
    for _, a in ipairs(data.accounts or {}) do
      if a.backends and #a.backends > 0 then
        if a.default then table.insert(names, 1, a.name) else table.insert(names, a.name) end
      end
    end
    if #names == 0 then
      vim.notify('No mail account set up: ~/.config/dotfiles/himalaya.toml (docs/himalaya.md)', vim.log.levels.ERROR)
      return
    end
    account_names = names
    on_done(names)
  end, { quiet = true })
end

-- open([account, mailbox]): the list of an account's mailbox (the default account, the inbox, when nil) in a tab
-- of its own, or in the window of this tab that already shows a list
function M.open(account, mailbox)
  if not account then
    return M.accounts(function(names) M.open(names[1], mailbox) end)
  end
  mailbox = (mailbox and mailbox ~= '') and mailbox or 'inbox'
  local win
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if lists[vim.api.nvim_win_get_buf(w)] then win = w end
  end
  local cur = vim.api.nvim_get_current_buf()
  local empty = vim.api.nvim_buf_get_name(cur) == '' and not vim.bo[cur].modified and
      vim.api.nvim_buf_line_count(cur) <= 1 and vim.api.nvim_buf_get_lines(cur, 0, 1, false)[1] == ''
  if win then vim.api.nvim_set_current_win(win) elseif not empty then vim.cmd.tabnew() end
  local name = 'mail://' .. account .. '/' .. mailbox
  -- case doesn't count: `inbox` (the role) is Gmail's `INBOX`, and macOS's buffer names ignore case anyway
  local buf
  for b, st in pairs(lists) do
    if st.account == account and st.mailbox:lower() == mailbox:lower() then buf = b end
  end
  if not buf then
    -- a buffer left with the name (not a list any more) would make the name fail: wipe it
    local stale = vim.fn.bufnr('^' .. vim.fn.escape(name, '^$.*~[]\\') .. '$')
    if stale ~= -1 and not lists[stale] then pcall(vim.api.nvim_buf_delete, stale, { force = true }) end
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(buf, name)
    vim.bo[buf].filetype = 'himalaya'
    vim.bo[buf].bufhidden = 'hide'
    lists[buf] = { account = account, mailbox = mailbox, page = 1, envelopes = {} }
    vim.api.nvim_create_autocmd('BufWipeout', { buffer = buf, callback = function() lists[buf] = nil end })
    require('user.himalaya.keymaps').list_keys(buf)
  end
  local old = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_buf(0, buf)
  if old ~= buf and vim.api.nvim_buf_get_name(old) == '' and not vim.bo[old].modified and
      vim.api.nvim_buf_line_count(old) <= 1 then
    pcall(vim.api.nvim_buf_delete, old, {})
  end
  vim.wo.cursorline, vim.wo.wrap, vim.wo.number, vim.wo.relativenumber = true, false, false, false
  M.reload(buf, 1)
end

-- context(): what an action acts on: { list = list buffer, account, mailbox, ids, envelopes, reader = reader
-- buffer or nil }. In a list, the message on the cursor's line or the lines of the visual selection; in a reader, its message.
local function context()
  local buf = vim.api.nvim_get_current_buf()
  local reader = readers[buf]
  local list = reader and reader.list or buf
  local state = lists[list]
  if not state then return nil end
  local envs = {}
  if reader then
    for _, env in ipairs(state.envelopes) do
      if env.id == reader.id then envs = { env } end
    end
    if #envs == 0 then envs = { { id = reader.id, flags = {} } } end
  else
    local first, last = vim.fn.line('.'), vim.fn.line('.')
    if vim.fn.mode():match('^[vV\22]') then
      first, last = math.min(vim.fn.line('v'), first), math.max(vim.fn.line('v'), last)
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<Esc>', true, false, true), 'nx', false)
    end
    for i = first, last do
      if state.envelopes[i] then table.insert(envs, state.envelopes[i]) end
    end
  end
  if #envs == 0 then return nil end
  return { list = list, account = state.account, mailbox = state.mailbox, envelopes = envs, ids = vim.tbl_map(function(e) return e.id end, envs),
    reader = reader and buf or state.reader }
end

-- close_reader(list): closes the windows showing the list's reader and wipes it
local function close_reader(list)
  local state = lists[list]
  local reader = state and state.reader
  if reader and vim.api.nvim_buf_is_valid(reader) then vim.api.nvim_buf_delete(reader, { force = true }) end
  if state then state.reader = nil end
end

-- html_text(html): an HTML body as plain text, through macOS's textutil (which loads nothing from the web:
-- -noload); without it, the tags removed
local function html_text(html)
  if vim.fn.executable('textutil') == 1 then
    local res = vim.system({ 'textutil', '-convert', 'txt', '-stdin', '-stdout', '-format', 'html', '-noload',
      '-inputencoding', 'UTF-8' }, { stdin = html, text = true }):wait()
    if res.code == 0 then return res.stdout end
  end
  local text = html:gsub('<[Ss][Tt][Yy][Ll][Ee].-</[Ss][Tt][Yy][Ll][Ee]>', ''):gsub('<[Bb][Rr]%s*/?>', '\n')
      :gsub('</[Pp]>', '\n\n'):gsub('<[^>]+>', ''):gsub('&nbsp;', ' '):gsub('&lt;', '<'):gsub('&gt;', '>')
      :gsub('&amp;', '&')
  return text
end

-- read([env]): the message on the cursor's line (or env) in the reader below the list, marked as read. The
-- reader shows its headers, its text (an HTML-only message as text) and its attachments.
function M.read(env)
  local ctx = context()
  if not ctx then return end
  env = env or ctx.envelopes[1]
  local list, state = ctx.list, lists[ctx.list]
  run(state.account, { 'message', 'read', '-m', state.mailbox, '--seen', env.id }, function(msg)
    if not vim.api.nvim_buf_is_valid(list) then return end
    local h = msg.headers or {}
    local lines = { 'From: ' .. addresses(h.from), 'To: ' .. addresses(h.to) }
    if h.cc and #h.cc > 0 then table.insert(lines, 'Cc: ' .. addresses(h.cc)) end
    vim.list_extend(lines, { 'Date: ' .. when(h.date, true), 'Subject: ' .. (h.subject or ''), '' })
    local body = msg.text or (msg.html and html_text(msg.html)) or ''
    vim.list_extend(lines, vim.split((body:gsub('\r\n', '\n'):gsub('\n+$', '')), '\n', { plain = true }))
    local files = vim.tbl_filter(function(p) return p.role == 'attachment' end, msg.parts or {})
    if #files > 0 then
      vim.list_extend(lines, { '', '-- ', 'Attachments (ga saves them):' })
      for _, p in ipairs(files) do
        table.insert(lines, string.format('[%s] %s  %s  %d KB', p.id, p.filename or '(no name)', p.mime or '',
          math.ceil((p.size or 0) / 1024)))
      end
    end

    local reader = state.reader
    if not (reader and vim.api.nvim_buf_is_valid(reader)) then
      reader = vim.api.nvim_create_buf(false, true)
      state.reader = reader
      vim.bo[reader].bufhidden = 'hide'
      vim.api.nvim_create_autocmd('BufWipeout', { buffer = reader, callback = function() readers[reader] = nil end })
      require('user.himalaya.keymaps').read_keys(reader)
    end
    readers[reader] = { list = list, id = env.id, html = msg.html }
    pcall(vim.api.nvim_buf_set_name, reader, 'mail://' .. state.account .. '/' .. state.mailbox .. '/' .. env.id)
    vim.bo[reader].modifiable = true
    vim.api.nvim_buf_set_lines(reader, 0, -1, false, lines)
    -- before nomodifiable: nvim's mail ftplugin sets options that count as changes
    vim.bo[reader].filetype = 'mail'
    vim.bo[reader].modifiable, vim.bo[reader].modified = false, false
    vim.bo[reader].readonly = true

    local win = vim.fn.win_findbuf(reader)[1]
    if not win then
      local list_win = vim.fn.win_findbuf(list)[1]
      if list_win then vim.api.nvim_set_current_win(list_win) end
      vim.cmd('belowright split')
      win = vim.api.nvim_get_current_win()
      vim.api.nvim_win_set_buf(win, reader)
      vim.api.nvim_win_set_height(win, math.floor(vim.o.lines * 0.6))
      if list_win then vim.api.nvim_set_current_win(list_win) end
    end
    vim.wo[win].wrap, vim.wo[win].linebreak = true, true
    vim.api.nvim_win_set_cursor(win, { 1, 0 })
    -- read on the server now: show it so in the list without asking again
    if not has_flag(env, 'seen') then
      env.flags = env.flags or {}
      table.insert(env.flags, { iana = 'seen' })
      render(list)
    end
  end)
end

-- step(delta): in a reader, the next (1) or previous (-1) message of its list
function M.step(delta)
  local ctx = context()
  if not ctx then return end
  local state = lists[ctx.list]
  for i, env in ipairs(state.envelopes) do
    if env.id == ctx.ids[1] and state.envelopes[i + delta] then
      for _, w in ipairs(vim.fn.win_findbuf(ctx.list)) do vim.api.nvim_win_set_cursor(w, { i + delta, 0 }) end
      return M.read(state.envelopes[i + delta])
    end
  end
end

-- after(ctx[, closes]): reloads the list an action came from; closes the reader when the action took its
-- message away (moved or deleted)
local function after(ctx, closes)
  if closes and ctx.reader then close_reader(ctx.list) end
  M.reload(ctx.list)
end

-- delete(): moves the messages to the trash (deletes them for good when they're in it already)
function M.delete()
  local ctx = context()
  if not ctx then return end
  run(ctx.account, vim.list_extend({ 'message', 'delete', '-m', ctx.mailbox }, ctx.ids), function() after(ctx, true) end)
end

-- move([to]): moves the messages to a mailbox of their account: to, or the one picked from its mailboxes
function M.move(to)
  local ctx = context()
  if not ctx then return end
  local function go(dest)
    run(ctx.account, vim.list_extend({ 'message', 'move', '--from', ctx.mailbox, '--to', dest }, ctx.ids),
      function() after(ctx, true) end)
  end
  if to then go(to) else M.pick_mailbox('move to', function(_, mailbox) go(mailbox) end, ctx.account) end
end

-- toggle(flag): adds the flag to the messages, or removes it when they all have it (flagged: starred in Gmail;
-- seen: read)
function M.toggle(flag)
  local ctx = context()
  if not ctx then return end
  local all = true
  for _, env in ipairs(ctx.envelopes) do all = all and has_flag(env, flag) end
  run(ctx.account, vim.list_extend({ 'flag', all and 'remove' or 'add', '-m', ctx.mailbox, '-f', flag }, ctx.ids),
    function() after(ctx) end)
end

-- page(delta): the next (1) or previous (-1) page of the list
function M.page(delta)
  local ctx = context()
  local list = ctx and ctx.list or vim.api.nvim_get_current_buf()
  local state = lists[list]
  if not state then return end
  if state.page + delta < 1 then return end
  M.reload(list, state.page + delta)
end

-- search(): asks for a query in himalaya's search language (from:alice is:unread has:attachment date:2w …) and
-- lists only the messages that match; an empty query lists them all again
function M.search()
  local ctx = context()
  local list = ctx and ctx.list or vim.api.nvim_get_current_buf()
  local state = lists[list]
  if not state then return end
  vim.ui.input({ prompt = 'Search ' .. state.mailbox .. ': ', default = state.query or '' }, function(query)
    if query == nil then return end
    state.query = vim.trim(query) ~= '' and vim.trim(query) or nil
    M.reload(list, 1)
  end)
end

-- close(): in a list, closes its tab (or the buffer, in the last tab) with its reader; in a reader, the reader
function M.close()
  local buf = vim.api.nvim_get_current_buf()
  if readers[buf] then
    close_reader(readers[buf].list)
    return
  end
  close_reader(buf)
  if #vim.api.nvim_list_tabpages() > 1 and #vim.api.nvim_tabpage_list_wins(0) == 1 then vim.cmd.tabclose() end
  if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
end

-- attachments(): saves the reader's attachments to the account's downloads-dir (~/Downloads)
function M.attachments()
  local ctx = context()
  if not ctx then return end
  run(ctx.account, { 'attachment', 'download', '-m', ctx.mailbox, ctx.ids[1] }, function(data)
    local paths = vim.tbl_map(function(a) return a.path end, data.attachments or {})
    vim.notify(#paths > 0 and 'Saved ' .. table.concat(paths, ', ') or 'No attachments', vim.log.levels.INFO)
  end)
end

-- browser(): opens the reader's HTML in the browser, from a file in nvim's temp directory
function M.browser()
  local reader = readers[vim.api.nvim_get_current_buf()]
  if not (reader and reader.html) then
    vim.notify('This message has no HTML', vim.log.levels.WARN)
    return
  end
  local file = vim.fn.tempname() .. '.html'
  vim.fn.writefile(vim.split(reader.html, '\n', { plain = true }), file)
  vim.ui.open(file)
end

local header_names = { 'To', 'Cc', 'Bcc', 'Subject', 'Attach' }

-- write(kind[, all]): a buffer to write a message in: kind is compose (new), reply (all = to everyone) or forward,
-- of the message the cursor is on. It starts with To, Cc, Bcc, Subject and Attach (a file to attach, one per
-- Attach line) and the body; :w sends it or saves it to the drafts (finish). It goes out from the account of the
-- list it was started from; a new one started elsewhere asks which account, when there are several.
function M.write(kind, all, account)
  local ctx = context()
  if kind ~= 'compose' and not ctx then return end
  account = account or (ctx and ctx.account)
  if not account then
    for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      local st = lists[vim.api.nvim_win_get_buf(w)]
      if st then account = st.account end
    end
  end
  if not account then
    return M.accounts(function(names)
      if #names == 1 then return M.write(kind, all, names[1]) end
      vim.ui.select(names, { prompt = 'Write from' }, function(name) if name then M.write(kind, all, name) end end)
    end)
  end
  if kind == 'compose' then ctx = nil end
  local args = { 'message', kind }
  if ctx then vim.list_extend(args, { '-m', ctx.mailbox, ctx.ids[1] }) end
  if all then table.insert(args, '--all') end
  vim.list_extend(args, { '--body', '' })
  run(account, args, function(t)
    local lines = {
      'To: ' .. addresses(t.to), 'Cc: ' .. addresses(t.cc), 'Bcc: ' .. addresses(t.bcc),
      'Subject: ' .. (t.subject or ''), 'Attach: ', '',
    }
    local body = vim.split(((t.body or ''):gsub('\n+$', '')), '\n', { plain = true })
    -- a reply or forward: a line to write on, then one between it and the quote
    if kind ~= 'compose' then vim.list_extend(lines, { '', '' }) end
    vim.list_extend(lines, body)

    vim.cmd(ctx and 'belowright split' or 'tabnew')
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_win_set_buf(0, buf)
    vim.api.nvim_buf_set_name(buf, 'mail://write/' .. buf)
    vim.bo[buf].buftype = 'acwrite'
    vim.bo[buf].bufhidden = 'wipe'
    vim.bo[buf].swapfile = false
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modified = false
    vim.bo[buf].filetype = 'mail'
    writes[buf] = { kind = kind, account = account, mailbox = ctx and ctx.mailbox, id = ctx and ctx.ids[1], list = ctx and ctx.list }
    vim.api.nvim_create_autocmd('BufWipeout', { buffer = buf, callback = function() writes[buf] = nil end })
    vim.api.nvim_create_autocmd('BufWriteCmd', { buffer = buf, callback = function() M.finish(buf) end })
    vim.api.nvim_win_set_cursor(0, kind == 'reply' and { 7, 0 } or { 1, #lines[1] })
  end)
end

-- finish(buf): asks whether to send the write buffer or save it to the drafts, then hands its headers and body
-- to himalaya (message compose, or reply / forward of the message it started from, which keeps the thread and a
-- forward's attachments). Sent, the buffer closes and the list it came from reloads.
function M.finish(buf)
  local state = writes[buf]
  if not state then return end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local headers, attach, body_start = {}, {}, #lines + 1
  for i, line in ipairs(lines) do
    if line == '' then
      body_start = i + 1
      break
    end
    local name, value = line:match('^(%a+):%s*(.-)%s*$')
    name = name and name:sub(1, 1):upper() .. name:sub(2):lower()
    if name == 'Attach' then
      if value ~= '' then table.insert(attach, vim.fn.expand(value)) end
    elseif name and vim.tbl_contains(header_names, name) then
      headers[name] = value
    end
  end
  local choice = vim.fn.confirm('Send this message?', '&Send\n&Draft\n&Cancel', 1)
  if choice ~= 1 and choice ~= 2 then return end
  vim.cmd.redraw() -- clears the confirm prompt, which would make the next message wait for Enter
  local to = split_addresses(headers.To or '')
  if choice == 1 and #to == 0 then
    vim.notify('No To: address', vim.log.levels.ERROR)
    return
  end

  local args = { 'message', state.kind }
  if state.id then vim.list_extend(args, { '-m', state.mailbox, state.id, '-P', 'none' }) end
  for _, field in ipairs({ { 'To', '--to' }, { 'Cc', '--cc' }, { 'Bcc', '--bcc' } }) do
    for _, a in ipairs(split_addresses(headers[field[1]] or '')) do vim.list_extend(args, { field[2], a }) end
  end
  if headers.Subject and headers.Subject ~= '' then vim.list_extend(args, { '--subject', headers.Subject }) end
  for _, file in ipairs(attach) do
    if vim.fn.filereadable(file) == 0 then
      vim.notify('No such file to attach: ' .. file, vim.log.levels.ERROR)
      return
    end
    vim.list_extend(args, { '--attach', file })
  end
  local body_file = vim.fn.tempname()
  vim.fn.writefile(vim.list_slice(lines, body_start), body_file)
  vim.list_extend(args, { '--body-file', body_file })
  vim.list_extend(args, choice == 1 and { '--send' } or { '--save', 'drafts' })
  run(state.account, args, function()
    vim.fn.delete(body_file)
    vim.notify(choice == 1 and 'Sent' or 'Saved to the drafts', vim.log.levels.INFO)
    if vim.api.nvim_buf_is_valid(buf) then
      vim.bo[buf].modified = false
      for _, w in ipairs(vim.fn.win_findbuf(buf)) do
        if #vim.api.nvim_tabpage_list_wins(vim.api.nvim_win_get_tabpage(w)) > 1 or #vim.api.nvim_list_tabpages() > 1 then
          vim.api.nvim_win_close(w, true)
        end
      end
      if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
    end
    if state.list and lists[state.list] then M.reload(state.list) end
  end)
end

-- pick_mailbox([title, on_pick, account]): the mailboxes of every account (or of one) in a picker, as
-- "account  mailbox", each account's inbox first; Enter opens the one picked as a list, or calls
-- on_pick(account, mailbox). The accounts are asked at the same time.
function M.pick_mailbox(title, on_pick, account)
  local function show(names)
    local found, left = {}, #names
    for i, name in ipairs(names) do
      local function done(data)
        local boxes = {}
        for _, mb in ipairs(data.mailboxes or {}) do
          if mb.role == 'inbox' then table.insert(boxes, 1, mb.name) else table.insert(boxes, mb.name) end
        end
        found[i] = boxes
        left = left - 1
        if left > 0 then return end
        local entries, picked = {}, {}
        for j, n in ipairs(names) do
          for _, box in ipairs(found[j] or {}) do
            table.insert(picked, { n, box })
            table.insert(entries, string.format('%d\t%s  %s', #picked, n, box))
          end
        end
        require('fzf-lua').fzf_exec(entries, require('user.fzf-lua.config').picker(title or 'mailboxes', {
          fzf_opts = { ['--no-multi'] = true, ['--delimiter'] = '\t', ['--with-nth'] = '2..' },
          actions = {
            enter = function(selected)
              local p = selected[1] and picked[tonumber(selected[1]:match('^(%d+)'))]
              if p then (on_pick or M.open)(p[1], p[2]) end
            end,
          },
        }))
      end
      run(name, { 'mailbox', 'list' }, done, { quiet = true, on_fail = function() done({}) end })
    end
  end
  if account then show({ account }) else M.accounts(show) end
end

return M
