-- Mail in nvim over the himalaya CLI (docs/himalaya.md): a list of a mailbox, a message to read below it and a
-- buffer to write in, all three from `himalaya --json`, so whatever accounts config/himalaya/config.toml and
-- ~/.himalayarc set up (Gmail and Posteo over IMAP and SMTP here) are what nvim shows. Each list belongs to one
-- account and everything done from it (reading, writing, moving) goes through that account (`-a`). Used by user/himalaya/keymaps (the
-- keys, which call the M. functions below) and user/himalaya/config (:Mail). Relies on `himalaya` 3 on PATH and
-- the JSON its commands print; pandoc (with config/himalaya/html.lua) turns an HTML body into
-- Markdown, macOS's textutil into text when pandoc is missing, and the reader lays it out itself
-- (user/messages/markdown and user/messages/wrap, as Slack's reader does); the rest is plain Lua.
--
-- Nothing is kept between sessions: each list asks himalaya again (R). Opening a message marks nothing: it stays
-- unread until e (read), s (starred and read) or U (unread) says what was done with it. An action (mark, star,
-- move, delete) is done in the list and the reader first, which show the next message at once, and then asked of
-- himalaya; if that fails, the list is reloaded and the error shown. Writing is a buffer of headers and a body; :w asks whether to send it or save it to the drafts, and
-- himalaya builds the message (encoding, threading headers, the answered flag, a forward's attachments). Enter
-- in the drafts writes a saved draft again; an action on the message being read goes on to the next one. A
-- view (this Mac's ~/.config/dotfiles/himalaya-views.lua) is a mailbox opened with a search; gS saves the
-- list's search as one.
--
-- A sidebar on the left of the tab (user/messages/sidebar) lists this Mac's views and each account's mailboxes
-- with their unread counts: the names from `mailbox list` at once, the counts from `mailbox list --counts` (one
-- IMAP STATUS per mailbox, so slow) in the background, when the sidebar opens, on R there, and after a list
-- reloads, at most once a minute per account (a store's counts: whenever a sync changed something).
--
-- Accounts that read a store (an account whose `account list` backends include pimdir: config/himalaya/config.toml
-- and the machine file, docs/himalaya.md "Reading from a store") are kept level with the server by neverest
-- (docs/neverest.md): `neverest sync -a <account>` runs every minute while a list of the account is open, and
-- about a second after each action; a sync that changed something reloads the account's open lists. Their
-- mailboxes are addressed by the id `mailbox list` gives (box()), not the name. Accounts not on a store ask the
-- server for each command and are never synced.
local M = {}

local ns = vim.api.nvim_create_namespace('user.himalaya')
local look = require('user.messages.look')
local markdown = require('user.messages.markdown')
local wrap = require('user.messages.wrap')
local cache = require('user.messages.cache')
local files = require('user.messages.files')
local triage = require('user.messages.triage')
local tasks = require('user.messages.tasks')

-- lists[buf] = { account, mailbox, page, query, envelopes, reader, drafts, loading }: a list buffer's state; reader is
-- its reader, loading true while himalaya is asked (reload), drafts true when the mailbox is the account's drafts (Enter writes a message there instead of reading it)
-- readers[buf] = { list, id, html, msg, links }: a reader buffer's state, list being the list it was opened from,
-- msg the message as himalaya read it (laid out again on a resize), links its links as layout put them ({ line,
-- from, to, url }, for gx)
-- writes[buf] = { kind, account, mailbox, id, list, thread }: a write buffer's state, kind being compose, reply,
-- forward or draft (a saved draft written again: id is the draft, thread its In-Reply-To and References)
local lists, readers, writes = {}, {}, {}

-- sidebar: the sidebar's provider (user/messages/sidebar), made at the end, once views and open exist
local sidebar = {}

-- stores[account] = true for an account that reads a neverest store (set by M.accounts, the one place that
-- decides it); ids[account][lower-case name | id | 'inbox'] = the mailbox's id in the store; sync: the neverest
-- sync (functions at the end of the file, which uses what they need)
local stores, ids = {}, {}
local sync = {}
local ticker

-- learn(account, mailboxes): remembers the ids of a store account's mailboxes, from a `mailbox list`
local function learn(account, mailboxes)
  if not stores[account] then return end
  local map = ids[account] or {}
  for _, mb in ipairs(mailboxes or {}) do
    if mb.id then
      map[mb.id:lower()] = mb.id
      map[(mb.name or ''):lower()] = mb.id
      if mb.role == 'inbox' then map.inbox = mb.id end
    end
  end
  ids[account] = map
end

-- box(account, name): the mailbox as a command takes it: its id on a store (which needs it for everything but
-- reading the inbox), else the name as it is
local function box(account, name)
  local map = ids[account]
  return map and map[name:lower()] or name
end

-- run(account, args, on_done[, opts]): runs `himalaya --json [-a <account>] <args>` without blocking nvim and calls on_done(data) with its
-- decoded output. A failure is shown and on_done isn't called; exit 3 (some messages failed, the rest done) shows
-- the errors and calls it. opts.quiet leaves out the "himalaya …" message while it runs; opts.on_fail is called
-- after a failure is shown (with its message); opts.relearn is for a list's reload on a store: a mailbox-not-found
-- the first time for an account (its ids weren't learned, a `mailbox list` at start failed) learns the ids again
-- and calls opts.relearned() instead of showing the error; opts.stdin is given to the command; opts.raw runs it without --json and calls
-- on_done(stdout), for `message compose` printing the message it built.
local run
local relearned = {}
function run(account, args, on_done, opts)
  opts = opts or {}
  if vim.fn.executable('himalaya') == 0 then
    vim.notify('himalaya is not installed: brew bundle (Brewfile)', vim.log.levels.ERROR)
    if opts.on_fail then opts.on_fail('himalaya is not installed') end
    return
  end
  if not opts.quiet then vim.api.nvim_echo({ { 'himalaya ' .. args[1] .. ' ' .. (args[2] or '') .. '…' } }, false, {}) end
  local cmd = opts.raw and { 'himalaya' } or { 'himalaya', '--json' }
  if account then vim.list_extend(cmd, { '-a', account }) end
  vim.system(vim.list_extend(cmd, args), { text = true, stdin = opts.stdin }, function(res)
    vim.schedule(function()
      if opts.raw then
        if res.code ~= 0 then
          vim.notify('himalaya' .. (account and ' (' .. account .. ')' or '') .. ': ' .. vim.trim(res.stderr or ''),
            vim.log.levels.ERROR)
          look.failed('mail:' .. (account or ''), vim.trim(res.stderr or ''))
          if opts.on_fail then opts.on_fail(vim.trim(res.stderr or '')) end
          return
        end
        vim.api.nvim_echo({ { '' } }, false, {})
        look.failed('mail:' .. (account or ''))
        return on_done(res.stdout or '')
      end
      local ok, data = pcall(vim.json.decode, res.stdout ~= '' and res.stdout or 'null',
        { luanil = { object = true, array = true } })
      if not ok then data = nil end
      if res.code ~= 0 and res.code ~= 3 then
        local msg = type(data) == 'table' and data.error or vim.trim(res.stderr or '')
        msg = msg ~= '' and msg or ('exit ' .. res.code)
        if opts.relearn and stores[account] and not relearned[account] and msg:find('mailbox-not-found', 1, true) then
          relearned[account] = true
          return run(account, { 'mailbox', 'list' }, function(d)
            learn(account, d.mailboxes)
            opts.relearned()
          end, { quiet = true, on_fail = opts.on_fail })
        end
        vim.notify('himalaya' .. (account and ' (' .. account .. ')' or '') .. ': ' .. msg, vim.log.levels.ERROR)
        look.failed('mail:' .. (account or ''), msg)
        if opts.on_fail then opts.on_fail(msg) end
        return
      end
      if type(data) == 'table' and data.errors and #data.errors > 0 then
        local msgs = vim.tbl_map(function(e) return type(e) == 'table' and (e.error or vim.inspect(e)) or tostring(e) end, data.errors)
        vim.notify('himalaya: ' .. table.concat(msgs, '\n'), vim.log.levels.WARN)
      end
      vim.api.nvim_echo({ { '' } }, false, {})
      look.failed('mail:' .. (account or ''))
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

-- stamp(iso): himalaya's date (2026-11-26T10:00:00Z or with an offset) as unix time; nil when it isn't one
local function stamp(iso)
  local y, mo, d, h, mi, s, rest = (iso or ''):match('^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)(.*)$')
  if not y then return nil end
  local sign, oh, om = rest:match('([+-])(%d%d):?(%d%d)')
  local offset = sign and (sign == '-' and -1 or 1) * (tonumber(oh) * 3600 + tonumber(om) * 60) or 0
  local now = os.time()
  local local_offset = now - os.time(os.date('!*t', now))
  return os.time({ year = y, month = mo, day = d, hour = h, min = mi, sec = s }) + local_offset - offset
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

-- automated(email): true for an address that only sends (no-reply, notifications, mailer-daemon, a calendar's
-- notification): the part before the @ holds one of those words as a whole, with prefixes or suffixes after
-- - . _ or + (no-reply-aws, calendar-notification, donotreply)
local function automated(email)
  local local_part = (email or ''):match('^([^@]+)@')
  if not local_part then return false end
  local text = '-' .. local_part:lower():gsub('[._+]', '-') .. '-'
  for _, pattern in ipairs({ '%-no%-?reply%-', '%-do%-?not%-?reply%-', '%-notifications?%-', '%-mailer%-?daemon%-' }) do
    if text:find(pattern) then return true end
  end
  return false
end

-- render(buf): writes a list buffer's envelopes, one line each: a gutter of 4 columns with • unread (bold, the
-- normal colour), * flagged and  attachment (a paperclip, Nerd Font; quiet) in the first three, the time (ending at column 9 as in
-- Slack's list), the sender (short, 16 columns, with an avatar) and the subject. A sender that only sends
-- (automated) has the whole row quiet, the • still bold. Where a mailbox's days mostly have one message
-- (look.dated) the day goes in the row after the marks, `•* Thu 27 Nov 14:02  ` (left out where the row above has
-- it; four columns wider than Slack's, which has no marks there), else each day has a line above its first message
-- (user/messages/look). The recipient in the sent and drafts mailboxes isn't known here, so always the sender.
-- Columns are computed from the line, as • and  take 3 bytes.
local function render(buf)
  local state = lists[buf]
  local lines, rows, stamps = {}, {}, {}
  -- a triage view: grouped by suggestion, each row's reason at its end, the day always in the row
  local function key(env) return triage.key_mail(state.account, env.messageId) end
  state.groups = state.triage and triage.order(state.envelopes, key) or nil
  for i, env in ipairs(state.envelopes) do stamps[i] = stamp(env.date) end
  local dated = state.triage or look.dated(stamps, #state.envelopes)
  local todo = (state.query or ''):match('is:flagged')
  local last_day
  for i, env in ipairs(state.envelopes) do
    local from = env.from and env.from[1]
    local name = from and (from.name or from.email) or ''
    local unread = not has_flag(env, 'seen')
    local bullet, flag, attach = unread and '•' or ' ', has_flag(env, 'flagged') and '*' or ' ', env.hasAttachment and '' or ' '
    local t = stamps[i]
    local day = t and os.date('%Y-%m-%d', t)
    local date = (dated and t and day ~= last_day) and look.day(t) or ''
    last_day = day
    local head, c0 = look.head(look.when(t), dated and date or nil, bullet .. flag .. attach)
    local name_col = #head
    head = head .. fit(look.short(name), 16)
    table.insert(rows, { unread = unread, quiet = automated(from and from.email), name = name, bullet = #bullet,
      flag = #bullet, attach = #bullet + #flag, marks_end = #bullet + #flag + #attach, date = c0, date_end = name_col - 2,
      name_col = name_col, name_end = #head })
    local line = head .. '  ' .. (env.subject or ''):gsub('[\r\n]', ' ')
    local s = state.triage and triage.get(key(env))
    -- in a task list (is:flagged), what's kept about the task: its title, your note, the agent's draft
    local label = not s and todo and env.messageId and tasks.label(key(env)) or ''
    rows[#rows].why = (s or label ~= '') and #line or nil
    if s then line = line .. '  · ' .. (s.kind == 'task' and s.title ~= '' and s.title or s.why or '') end
    if label ~= '' then line = line .. '  · ' .. label end
    table.insert(lines, line)
  end
  if #lines == 0 then
    lines = { state.loading and 'Asking mail…' or state.query and 'No message matches ' .. state.query or 'No messages' }
  end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  if not dated then look.days(buf, ns, stamps) end
  if state.groups then triage.mark(buf, ns, state.groups) end
  for i, r in ipairs(rows) do
    local l = i - 1
    if r.why then vim.api.nvim_buf_set_extmark(buf, ns, l, r.why, { end_col = #lines[i], hl_group = 'MessagesQuiet', priority = 210 }) end
    -- the quiet marks: * and @ (the • is the text's colour, bold)
    vim.api.nvim_buf_set_extmark(buf, ns, l, r.flag, { end_col = r.marks_end, hl_group = 'MailMarks', priority = 200 })
    vim.api.nvim_buf_set_extmark(buf, ns, l, r.date, { end_col = r.date_end, hl_group = 'MailDate' })
    look.avatar(buf, ns, l, r.name_col, r.name, r.name_end, r.quiet)
    if r.quiet then
      vim.api.nvim_buf_set_extmark(buf, ns, l, r.name_end, { end_col = #lines[i], hl_group = 'MessagesQuiet' })
    end
    if r.unread then
      -- bold all through, but an automated row's subject and name stay quiet: only the • stands out
      vim.api.nvim_buf_set_extmark(buf, ns, l, 0, { end_col = r.quiet and r.bullet or #lines[i], hl_group = 'MailUnread',
        priority = 200 })
    end
  end
  local bar = string.format(' page %d  %d of %s%s', state.page, #state.envelopes, state.total or '?',
    state.query and ('  matching ' .. state.query) or '') .. (state.triage and triage.bar() or '')
  local info = { key = 'mail:' .. state.account, title = function() return state.account .. ': ' .. state.mailbox end,
    busy = function() return state.loading end,
    span = function(line) if state.envelopes[line] then return line, line end end }
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    look.window(win, 'list', info)
    vim.wo[win].winbar = bar
  end
end

-- reload(buf[, page, on_done, quiet]): asks himalaya for the list buffer's mailbox again (its search when it
-- has one), then calls on_done(); quiet (a background reload) shows neither the command nor "refreshing…"
function M.reload(buf, page, on_done, quiet)
  buf = buf or vim.api.nvim_get_current_buf()
  local state = lists[buf]
  if not state then return end
  state.page = page or state.page
  local args = state.query and { 'envelope', 'search', '--sort', 'newest-first' } or { 'envelope', 'list' }
  vim.list_extend(args, { '-m', box(state.account, state.mailbox), '--page', tostring(state.page) })
  if state.query then table.insert(args, state.query) end
  state.loading = not quiet
  state.seq = (state.seq or 0) + 1
  local seq = state.seq
  render(buf)
  -- an answer that isn't the last asked for is dropped (two reloads in flight can come back in either order);
  -- one that left the list marked stale (a sync, or an action, finished meanwhile) is followed by another
  local function finished()
    if state.stale and lists[buf] then
      state.stale = nil
      M.reload(buf, nil, nil, true)
    end
  end
  run(state.account, args, function(data)
    if state.seq ~= seq then return end
    state.loading = false
    if not vim.api.nvim_buf_is_valid(buf) then return end
    state.envelopes = data.envelopes or {}
    state.total = data.total
    render(buf)
    sidebar.listed(state.account)
    if on_done then on_done() end
    finished()
  end, { quiet = quiet, relearn = true, relearned = function() M.reload(buf, page, on_done, quiet) end,
    on_fail = function()
      if state.seq ~= seq then return end
      state.loading = false
      look.redraw()
      finished()
    end })
end

-- is_drafts(account, mailbox, on_done): calls on_done(true) when the mailbox is the account's drafts: named
-- drafts (the role, or Posteo's Drafts) or the one the account marks with the drafts role (Gmail's, in any
-- language). Each account's roles are asked once per nvim.
local roles = {}
local function is_drafts(account, mailbox, on_done)
  local name = mailbox:lower()
  if name == 'drafts' or name:match('/drafts$') then return on_done(true) end
  local function check() on_done(roles[account][name] == 'drafts' or roles[account][box(account, mailbox):lower()] == 'drafts') end
  if roles[account] then return check() end
  run(account, { 'mailbox', 'list' }, function(data)
    roles[account] = {}
    for _, mb in ipairs(data.mailboxes or {}) do
      if mb.role then
        roles[account][mb.name:lower()] = mb.role
        if mb.id then roles[account][mb.id:lower()] = mb.role end
      end
    end
    check()
  end, { quiet = true })
end

local views_file = vim.fn.expand('~/.config/dotfiles/himalaya-views.lua')

-- views(names): the saved views of the accounts in names, each { name, account, mailbox, search }, as this
-- Mac's views_file lists them (setup_machine makes it from config/machine); read each time, so gS's and a hand
-- edit show at once. A file that doesn't load is reported and gives none.
local function views(names)
  if vim.fn.filereadable(views_file) == 0 then return {} end
  local ok, all = pcall(dofile, views_file)
  if not ok or type(all) ~= 'table' then
    vim.notify(vim.fn.fnamemodify(views_file, ':~') .. ': ' .. (ok and 'returns no list' or tostring(all)),
      vim.log.levels.ERROR)
    return {}
  end
  return vim.tbl_filter(function(v) return type(v) == 'table' and vim.tbl_contains(names, v[2]) end, all)
end

-- command(args): :Mail's arguments, [<account>] [<view> | <mailbox>]: the account when the first one names one,
-- the rest the name of one of its views, else a mailbox (which may hold spaces, "[Gmail]/Sent Mail")
function M.command(args)
  M.accounts(function(names)
    local account
    if args[1] and vim.tbl_contains(names, args[1]) then account = table.remove(args, 1) end
    account = account or names[1]
    local rest = table.concat(args, ' ')
    for _, v in ipairs(views({ account })) do
      if v[1] == rest then return M.open(account, v[3], v[4], v[5]) end
    end
    M.open(account, rest)
  end)
end

-- accounts(on_done): calls on_done(names) with the accounts that have a backend set up on this Mac, the default
-- first; asked once per nvim. An account in the shared config without this Mac's logins has none and is left out.
-- It also finds out which of them read a store: the pimdir backend of `account list`, which is what himalaya
-- reads the account from, so there is no second list of them to keep.
local account_names
function M.accounts(on_done)
  if account_names then return on_done(account_names) end
  run(nil, { 'account', 'list' }, function(data)
    local names = {}
    for _, a in ipairs(data.accounts or {}) do
      if a.backends and #a.backends > 0 then
        if a.default then table.insert(names, 1, a.name) else table.insert(names, a.name) end
        stores[a.name] = vim.tbl_contains(a.backends, 'pimdir') or nil
      end
    end
    if #names == 0 then
      vim.notify('No mail account set up: ~/.config/dotfiles/himalaya.toml (docs/himalaya.md)', vim.log.levels.ERROR)
      return
    end
    -- a store's mailbox ids, before anything is opened: every command on it needs them
    local left = 0
    for _, name in ipairs(names) do
      if stores[name] then left = left + 1 end
    end
    local function done()
      account_names = names
      on_done(names)
    end
    if left == 0 then return done() end
    for _, name in ipairs(names) do
      if stores[name] then
        local function got(mailboxes)
          learn(name, mailboxes)
          left = left - 1
          if left == 0 then done() end
        end
        run(name, { 'mailbox', 'list' }, function(d) got(d.mailboxes) end, { quiet = true, on_fail = function() got({}) end })
      end
    end
  end, { quiet = true })
end

-- open([account, mailbox, search, kind]): the list of an account's mailbox (the default account, the inbox, when
-- nil) in a tab of its own, or in the window of this tab that already shows a list; with search, only the
-- messages matching it (a view), else all of them; kind 'triage' (a view's fifth field) groups them by what
-- inbox_triage suggested (user/messages/triage)
function M.open(account, mailbox, search, kind)
  if not account then
    return M.accounts(function(names) M.open(names[1], mailbox, search, kind) end)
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
    if st.account == account and box(account, st.mailbox):lower() == box(account, mailbox):lower() then buf = b end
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
    is_drafts(account, mailbox, function(drafts) if lists[buf] then lists[buf].drafts = drafts end end)
    vim.api.nvim_create_autocmd('BufWipeout', { buffer = buf, callback = function() lists[buf] = nil end })
    -- a list hidden while a sync brought something in is read again when it is shown
    vim.api.nvim_create_autocmd('BufWinEnter', { buffer = buf, callback = function()
      local st = lists[buf]
      if not st then return end
      if stores[st.account] then sync.start() end
      if st.stale then vim.schedule(function() sync.reload(buf) end) end
    end })
    require('user.himalaya.keymaps').list_keys(buf)
  end
  local old = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_buf(0, buf)
  if old ~= buf and vim.api.nvim_buf_get_name(old) == '' and not vim.bo[old].modified and
      vim.api.nvim_buf_line_count(old) <= 1 then
    pcall(vim.api.nvim_buf_delete, old, {})
  end
  vim.wo.cursorline, vim.wo.wrap, vim.wo.number, vim.wo.relativenumber = true, false, false, false
  lists[buf].query = search
  -- a triage view and the plain mailbox share the buffer: the kind of the last open counts
  local was = lists[buf].triage
  lists[buf].triage = kind == 'triage' or nil
  if lists[buf].triage and not was then
    triage.select_keys(buf, function() return lists[buf] and lists[buf].groups end)
  elseif was and not lists[buf].triage then
    for _, obj in ipairs({ 'ip', 'ap' }) do
      pcall(vim.keymap.del, { 'x', 'o' }, obj, { buffer = buf })
    end
  end
  sidebar.show()
  M.reload(buf, 1)
  -- the minute timer syncs at once when it starts; opening another list of a running one syncs about now
  if stores[account] then
    if ticker then sync.later(account) else sync.start() end
  end
end

-- context(): what an action acts on: { list = list buffer, account, mailbox, ids, envelopes, reader = reader
-- buffer or nil }. In a list, the message on the cursor's line or the lines of the visual selection; in a
-- reader, its message.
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

-- the pandoc filter that flattens a mail's layout tables and drops its pictures and hidden text
local html_filter = vim.fn.fnamemodify(vim.uv.fs_realpath(vim.fn.stdpath('config')) or '', ':h') .. '/himalaya/html.lua'

-- html_text(html): an HTML body as text and whether that text is plain: Markdown through pandoc and html_filter
-- (headings, bold, links, lists and quotes kept, layout tables and pictures gone; GitHub's flavour without raw
-- HTML, a paragraph on one line, so user/messages/markdown reads it simply); without pandoc, plain text through
-- macOS's textutil (which loads nothing from the web: -noload); without either, the tags removed. Nothing is
-- fetched from the web.
local function html_text(html)
  if vim.fn.executable('pandoc') == 1 then
    local res = vim.system({ 'pandoc', '-f', 'html', '-t', 'gfm-raw_html', '--wrap=none', '-L', html_filter },
      { stdin = html, text = true }):wait()
    if res.code == 0 then return res.stdout, false end
  end
  if vim.fn.executable('textutil') == 1 then
    local res = vim.system({ 'textutil', '-convert', 'txt', '-stdin', '-stdout', '-format', 'html', '-noload',
      '-inputencoding', 'UTF-8' }, { stdin = html, text = true }):wait()
    if res.code == 0 then return res.stdout, true end
  end
  local text = html:gsub('<[Ss][Tt][Yy][Ll][Ee].-</[Ss][Tt][Yy][Ll][Ee]>', ''):gsub('<[Bb][Rr]%s*/?>', '\n')
      :gsub('</[Pp]>', '\n\n'):gsub('<[^>]+>', ''):gsub('&nbsp;', ' '):gsub('&lt;', '<'):gsub('&gt;', '>')
      :gsub('&amp;', '&')
  return text, true
end

-- bodies[msg] = { text, plain }: a message's body as html_text gave it (the HTML part, since a mail's plain-text
-- part is often an afterthought, else the plain text), kept while the message is, so a new layout (a resize)
-- doesn't run pandoc again
local bodies = setmetatable({}, { __mode = 'k' })
local function body_of(msg)
  if not bodies[msg] then
    local text, plain
    if msg.html then text, plain = html_text(msg.html) else text, plain = msg.text or '', true end
    bodies[msg] = { text = text, plain = plain }
  end
  return bodies[msg].text, bodies[msg].plain
end

-- names(list): the addresses' names (the address where there is none), for the reader's to and cc
local function names(list)
  return table.concat(vim.tbl_map(function(a) return (a.name and a.name ~= '') and a.name or a.email end, list or {}),
    ', ')
end

-- layout(msg, width): a message read by himalaya (`message read`) laid out for a reader width columns wide, as
-- Slack's reader lays out a message (user/slack/chat, show): the subject in bold; the sender's name (the
-- initials go before it: avatar), its address and the day and time, quiet; to and cc quiet under the name; the
-- body under the name too (3 columns, the initials' width), at most 80 columns of it, laid out here by
-- user/messages/markdown and user/messages/wrap (window wrap would count a hidden link's address); a quote behind a
-- quiet bar with who wrote it above, a list's marker hanging, links as their label; then the attachments, which
-- ga saves. Returns { lines, hls = { { line, from, to, group } }, links = { { line, from, to, url } }, avatar = {
-- line, name, name_end } } (0-based lines, byte columns). Also M.layout, to try it without a reader.
local function layout(msg, width)
  local h = msg.headers or {}
  local lines, hls, links = {}, {}, {}
  local function put(text, group, from)
    table.insert(lines, text)
    if group then table.insert(hls, { #lines - 1, from or 0, #text, group }) end
  end
  local function put_wrapped(wl)
    for _, l in ipairs(wl) do
      table.insert(lines, l.text)
      for _, m in ipairs(l.marks) do table.insert(hls, { #lines - 1, m[1], m[2], m[3] }) end
      for _, k in ipairs(l.links) do table.insert(links, { #lines - 1, k[1], k[2], k[3] }) end
    end
  end
  local indent = '   '
  local text_width = math.min(width, #indent + 80)
  put((h.subject or '') ~= '' and h.subject or '(no subject)', 'MailSubject')
  local from = h.from and h.from[1]
  local avatar
  if from then
    local name = (from.name and from.name ~= '') and from.name or from.email
    local line = name .. ((name ~= from.email) and ('  <' .. from.email .. '>') or '')
    local t = stamp(h.date)
    line = line .. (t and ('   ' .. look.when(t, true)) or '')
    put(line, 'MessagesQuiet', #name)
    avatar = { #lines - 1, name, #name }
  else
    put(indent .. look.when(stamp(h.date), true), 'MessagesQuiet')
  end
  local quiet = { 'MessagesQuiet' }
  for _, field in ipairs({ { 'to', h.to }, { 'cc', h.cc } }) do
    if field[2] and #field[2] > 0 then
      put_wrapped(wrap.lines({ { text = field[1] .. ' ' .. names(field[2]), hls = quiet } }, text_width,
        { { text = indent } }, { { text = indent .. '   ' } }))
    end
  end
  put('')

  local text, plain = body_of(msg)
  local bar = { text = '┃ ', hls = { 'MessagesQuoteBar' } }
  for _, block in ipairs(markdown.blocks(text, plain)) do
    local lead = { { text = indent } }
    if block.quote then table.insert(lead, bar) end
    if block.kind == 'blank' then
      if block.quote then put_wrapped(wrap.lines({}, text_width, lead)) else put('') end
    elseif block.kind == 'code' then
      -- as it is, never wrapped: in the prefix, which keeps its spaces
      table.insert(lead, { text = block.text, hls = { 'MessagesCode' } })
      put_wrapped(wrap.lines({}, math.huge, lead))
    elseif block.kind == 'rule' then
      local w = 0
      for _, p in ipairs(lead) do w = w + wrap.width(p.text) end
      table.insert(lead, { text = string.rep('─', math.max(text_width - w, 3)), hls = quiet })
      put_wrapped(wrap.lines({}, math.huge, lead))
    elseif block.kind == 'head' then
      put_wrapped(wrap.lines({ { text = block.text, hls = quiet } }, text_width, lead))
    else
      -- a line's own indent (a nested list) goes in the prefix, since wrap drops spaces at a line's start
      local pad, rest = block.text:match('^(%s*)(.*)$')
      local first, hang = vim.list_extend({}, lead), vim.list_extend({}, lead)
      table.insert(first, { text = pad })
      table.insert(hang, { text = pad .. string.rep(' ', markdown.hang(rest)) })
      put_wrapped(wrap.lines(markdown.spans(rest, block.hls, plain), text_width, first, hang))
    end
  end

  local files = vim.tbl_filter(function(p) return p.role == 'attachment' end, msg.parts or {})
  if #files > 0 then
    put('')
    put(indent .. 'Attachments (ga saves them)', 'MessagesQuiet')
    for _, p in ipairs(files) do
      local name = indent .. '📎 ' .. (p.filename or '(no name)')
      put(name .. string.format('  %s  %d KB', p.mime or '', math.ceil((p.size or 0) / 1024)), 'MessagesQuiet', #name)
    end
  end
  return { lines = lines, hls = hls, links = links, avatar = avatar }
end
M.layout = layout

-- draw(reader[, keep]): the reader's message (readers[reader].msg) laid out for its window's width, the lines
-- and highlights replacing what it showed, its links kept for gx (M.link); keep: the cursor stays where it was
-- (a resize), else it goes to the top
local function draw(reader, keep)
  local r = readers[reader]
  local win = vim.fn.win_findbuf(reader)[1]
  if not (r and win) then return end
  local state = lists[r.list]
  local out = layout(r.msg, vim.api.nvim_win_get_width(win) - 2)
  r.links = out.links
  local cursor = keep and vim.api.nvim_win_get_cursor(win)
  -- a reader shown before is readonly: writing the next message into it would warn (W10)
  vim.bo[reader].readonly, vim.bo[reader].modifiable = false, true
  vim.api.nvim_buf_set_lines(reader, 0, -1, false, out.lines)
  -- the filetype for lualine (before nomodifiable: an ftplugin may set options that count as changes); the
  -- highlighting is layout's, so markdown's is stopped
  if vim.bo[reader].filetype ~= 'markdown.himalaya' then
    vim.bo[reader].filetype = 'markdown.himalaya'
    -- markdown's ftplugin binds ]] and [[ (sections) for the buffer: the reader's keys go on after it
    require('user.himalaya.keymaps').read_keys(reader)
  end
  pcall(vim.treesitter.stop, reader)
  vim.bo[reader].syntax = 'OFF'
  vim.bo[reader].modifiable, vim.bo[reader].modified, vim.bo[reader].readonly = false, false, true
  vim.api.nvim_buf_clear_namespace(reader, ns, 0, -1)
  for _, m in ipairs(out.hls) do
    vim.api.nvim_buf_set_extmark(reader, ns, m[1], m[2], { end_col = m[3], hl_group = m[4], strict = false })
  end
  if out.avatar then look.avatar(reader, ns, out.avatar[1], 0, out.avatar[2], out.avatar[3]) end
  vim.wo[win].wrap, vim.wo[win].linebreak, vim.wo[win].breakindent = true, true, true
  vim.wo[win].conceallevel = 0
  vim.api.nvim_win_set_cursor(win, cursor and { math.min(cursor[1], #out.lines), cursor[2] } or { 1, 0 })
  if not state then return end
  local index = 0
  for i, e in ipairs(state.envelopes) do if e.id == r.id then index = i end end
  look.window(win, 'reader', { key = 'mail:' .. state.account,
    title = function() return state.account .. ': ' .. state.mailbox end, busy = function() return state.loading end,
    span = function() return 1, vim.api.nvim_buf_line_count(reader) end })
  vim.wo[win].winbar = ' ' .. (state.account .. ' · ' .. state.mailbox):gsub('%%', '%%%%') .. '%=' ..
      (index > 0 and index or '?') .. ' of ' .. #state.envelopes .. ' '
end

-- read([env, list]): the message on the cursor's line (or env of list) in the reader below the list, marked as
-- read, laid out by layout. In the drafts, the message opens for writing instead (edit).
function M.read(env, list)
  if not list then
    local ctx = context()
    if not ctx then return end
    env, list = env or ctx.envelopes[1], ctx.list
  end
  local state = lists[list]
  if state.drafts then return M.edit(list, env) end
  -- no --seen: opening marks nothing; a message stays unread until e, s or U says what was done with it
  run(state.account, { 'message', 'read', '-m', box(state.account, state.mailbox), env.id }, function(msg)
    if not vim.api.nvim_buf_is_valid(list) then return end
    local reader = state.reader
    if not (reader and vim.api.nvim_buf_is_valid(reader)) then
      reader = vim.api.nvim_create_buf(false, true)
      state.reader = reader
      vim.bo[reader].bufhidden = 'hide'
      vim.api.nvim_create_autocmd('BufWipeout', { buffer = reader, callback = function() readers[reader] = nil end })
      require('user.himalaya.keymaps').read_keys(reader)
    end
    readers[reader] = { list = list, id = env.id, html = msg.html, msg = msg }
    pcall(vim.api.nvim_buf_set_name, reader, 'mail://' .. state.account .. '/' .. state.mailbox .. '/' .. env.id)
    if not vim.fn.win_findbuf(reader)[1] then
      local list_win = vim.fn.win_findbuf(list)[1]
      if list_win then vim.api.nvim_set_current_win(list_win) end
      vim.cmd('belowright split')
      local win = vim.api.nvim_get_current_win()
      vim.api.nvim_win_set_buf(win, reader)
      vim.api.nvim_win_set_height(win, math.floor(vim.o.lines * 0.6))
      if list_win then vim.api.nvim_set_current_win(list_win) end
    end
    draw(reader)
    look.paint(list)
  end)
end

-- link(): gx in the reader: opens the link under the cursor, else the nearest one on its line (the text shows
-- only a link's label, the address is kept in readers[buf].links); off any link, the address under the cursor
function M.link()
  local buf = vim.api.nvim_get_current_buf()
  local pos = vim.api.nvim_win_get_cursor(0)
  local best, dist
  for _, k in ipairs((readers[buf] or {}).links or {}) do
    if k[1] == pos[1] - 1 then
      local d = (pos[2] < k[2] and k[2] - pos[2]) or (pos[2] >= k[3] and pos[2] - k[3] + 1) or 0
      if not dist or d < dist then best, dist = k, d end
    end
  end
  if best then return vim.ui.open(best[4]) end
  local word = vim.fn.expand('<cfile>')
  if word:match('^%a[%w+.-]*:') then vim.ui.open(word) end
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

-- act(ctx, removes, args, apply): an action on ctx's messages (delete, move: removes; star, mark: apply
-- changes each envelope), done in the list first and then asked of himalaya with args, so the key doesn't wait
-- for it. When it was on the message the reader shows (in the reader, or on its line of the list), the reader
-- shows the list's next one at once, found by id, so a mailbox is gone through one decision per message.
-- Without a next one (the end of the page, or the action was on other messages), a message moved or deleted
-- closes the reader, and one starred or marked stays in it. When the last action in flight on the list has
-- finished, or one failed (himalaya's error is shown), the list is asked again so it is what the mailbox is.
local inflight = {}

-- queues[account] = { items = { { args, done, failed } }, running }: the commands of an account's actions, one
-- at a time in the order of the keys (`s` then `e` on a message must not race: the server, or the store's
-- queue, would see them in either order). The screen doesn't wait for them.
local queues = {}
local function queue_of(account)
  queues[account] = queues[account] or { items = {} }
  return queues[account]
end
local function pump(account)
  local q = queue_of(account)
  if q.running or #q.items == 0 then return end
  local item = table.remove(q.items, 1)
  q.running = true
  run(account, item.args, function()
    q.running = false
    item.done()
    pump(account)
  end, { quiet = true, on_fail = function()
    q.running = false
    item.failed()
    pump(account)
  end })
end

local function act(ctx, removes, args, apply)
  local list, state = ctx.list, lists[ctx.list]
  local shown = ctx.reader and readers[ctx.reader]
  local next_id
  if shown and #ctx.ids == 1 and shown.id == ctx.ids[1] then
    for i, env in ipairs(state.envelopes) do
      if env.id == ctx.ids[1] and state.envelopes[i + 1] then next_id = state.envelopes[i + 1].id end
    end
  end
  if removes then
    local gone = {}
    for _, id in ipairs(ctx.ids) do gone[id] = true end
    state.envelopes = vim.tbl_filter(function(e) return not gone[e.id] end, state.envelopes)
    if type(state.total) == 'number' then state.total = math.max(0, state.total - #ctx.ids) end
  else
    for _, env in ipairs(ctx.envelopes) do apply(env) end
  end
  render(list)
  if next_id then
    for i, env in ipairs(state.envelopes) do
      if env.id == next_id then
        for _, w in ipairs(vim.fn.win_findbuf(list)) do vim.api.nvim_win_set_cursor(w, { i, 0 }) end
        M.read(env, list)
      end
    end
  elseif removes and ctx.reader then
    close_reader(list)
  end
  inflight[list] = (inflight[list] or 0) + 1
  local function settled()
    inflight[list] = inflight[list] - 1
    if inflight[list] == 0 and lists[list] then sync.reload(list) end
  end
  table.insert(queue_of(ctx.account).items, { args = args, done = function()
    sync.later(ctx.account)
    settled()
  end, failed = settled })
  pump(ctx.account)
end

-- delete(): moves the messages to the trash (deletes them for good when they're in it already)
function M.delete()
  local ctx = context()
  if not ctx then return end
  act(ctx, true, vim.list_extend({ 'message', 'delete', '-m', box(ctx.account, ctx.mailbox) }, ctx.ids))
end

-- move([to]): moves the messages to a mailbox of their account: to, or the one picked from its mailboxes
function M.move(to)
  local ctx = context()
  if not ctx then return end
  local function go(dest)
    act(ctx, true, vim.list_extend({ 'message', 'move', '--from', box(ctx.account, ctx.mailbox), '--to',
      box(ctx.account, dest) }, ctx.ids))
  end
  if to then go(to) else M.pick_mailbox('move to', function(_, mailbox) go(mailbox) end, ctx.account) end
end

-- set(ctx, names, on): adds (on) or removes the flags on ctx's messages, in the list at once and then through
-- himalaya. In a list that only shows unread mail (a search with is:unread), messages marked read leave it.
local function set(ctx, names, on)
  local args = { 'flag', on and 'add' or 'remove', '-m', box(ctx.account, ctx.mailbox) }
  for _, name in ipairs(names) do vim.list_extend(args, { '-f', name }) end
  vim.list_extend(args, ctx.ids)
  local query = lists[ctx.list].query or ''
  if on and vim.tbl_contains(names, 'seen') and query:match('is:unread') then return act(ctx, true, args) end
  act(ctx, false, args, function(env)
    env.flags = vim.tbl_filter(function(f) return not vim.tbl_contains(names, f.iana) end, env.flags or {})
    if on then for _, name in ipairs(names) do table.insert(env.flags, { iana = name }) end end
  end)
end

-- mark(read): e (read) and U (unread): marks the messages read or unread, one way only, so a selection of both
-- kinds never flips. Unread means not handled yet (docs/himalaya.md, "Going through a mailbox"). In a list of
-- the tasks (a search with is:flagged, as the starred view is), e is a task finished, as e in Slack's Later: the
-- star goes too and the message leaves the list.
-- handled(ctx, did): e or s told triage what was done with the messages (user/messages/triage); did =
-- 'finished': the tasks are done, their kept titles go
local function handled(ctx, did)
  for _, env in ipairs(ctx.envelopes) do
    local key = triage.key_mail(ctx.account, env.messageId)
    if did == 'finished' then
      tasks.finished(key)
    else
      local from = env.from and env.from[1]
      triage.handled(key, did, (from and (from.name or from.email) or '') .. ', "' .. (env.subject or '') .. '"')
    end
  end
end

function M.mark(read)
  local ctx = context()
  if not ctx then return end
  if read then handled(ctx, 'read') end
  if read and (lists[ctx.list].query or ''):match('is:flagged') then
    handled(ctx, 'finished')
    local function flag(op, name)
      return vim.list_extend({ 'flag', op, '-m', box(ctx.account, ctx.mailbox), '-f', name }, vim.deepcopy(ctx.ids))
    end
    table.insert(queue_of(ctx.account).items, { args = flag('add', 'seen'), done = function() end, failed = function() end })
    return act(ctx, true, flag('remove', 'flagged'))
  end
  set(ctx, { 'seen' }, read)
end

-- star(): s: stars the messages and marks them read, as a task is handled (it lives in the starred view, not
-- among the unread); when they're all starred already, takes the star away and leaves them read
function M.star()
  local ctx = context()
  if not ctx then return end
  local all = true
  for _, env in ipairs(ctx.envelopes) do all = all and has_flag(env, 'flagged') end
  if all then
    handled(ctx, 'finished')
    return set(ctx, { 'flagged' }, false)
  end
  handled(ctx, 'task')
  set(ctx, { 'flagged', 'seen' }, true)
end

-- a draft from the inbox agent shows its ✉ in the open task lists at once (user/messages/tasks)
tasks.on_draft(function()
  for buf, state in pairs(lists) do
    if vim.api.nvim_buf_is_valid(buf) and state.envelopes and (state.query or ''):match('is:flagged') then render(buf) end
  end
end)

-- in_todo(ctx): whether the action is in a task list (a search with is:flagged, as the todo view is) or its
-- reader; says where to go when not
local function in_todo(ctx)
  if (lists[ctx.list].query or ''):match('is:flagged') then return true end
  vim.notify('That works on a task: s it, then use the todo view (inbox todo)', vim.log.levels.INFO)
end

local function sender(env)
  local from = env.from and env.from[1]
  return from and (from.name and (from.name .. ' <' .. (from.email or '') .. '>') or from.email) or ''
end

-- note(): ,n in a task list or its reader: your own note on the task, what to do and how, in a window of its
-- own (user/codetour/editor), kept with the title triage gave it (user/messages/tasks) and shown at the end of
-- its row; saved empty, it goes. e finishing the task drops it.
function M.note()
  local ctx = context()
  if not ctx or not in_todo(ctx) then return end
  local env = ctx.envelopes[1]
  if not env.messageId then return vim.notify('This message has no Message-ID to keep a note by', vim.log.levels.WARN) end
  local key = triage.key_mail(ctx.account, env.messageId)
  local task = tasks.get(key)
  require('user.codetour.editor').edit({ text = task and task.note or '', title = 'note · ' .. (env.subject or ''),
    at_cursor = true, on_save = function(text)
      tasks.set_note(key, text, sender(env) .. ', "' .. (env.subject or '') .. '"')
      if vim.api.nvim_buf_is_valid(ctx.list) then render(ctx.list) end
    end })
end

-- hand_over([ctx]): p in a task list (the selection's tasks, or the cursor's) or its reader: each message read
-- (without --seen) and handed with its kept title and your note to the inbox agent (user/messages/tasks), which
-- drafts an answer for r to start from; nothing is sent
function M.hand_over(ctx)
  ctx = ctx or context()
  if not ctx or not in_todo(ctx) then return end
  local read, left = {}, #ctx.envelopes
  -- once every message is read (or failed to be), the ones read go over, in the list's order
  local function one_done()
    left = left - 1
    if left > 0 then return end
    local items = {}
    for i = 1, #ctx.envelopes do if read[i] then table.insert(items, read[i]) end end
    if #items > 0 and tasks.hand_over(items) then
      vim.notify(#items .. (#items == 1 and ' task' or ' tasks') .. ' handed to the inbox agent', vim.log.levels.INFO)
    end
  end
  for i, env in ipairs(ctx.envelopes) do
    run(ctx.account, { 'message', 'read', '-m', box(ctx.account, ctx.mailbox), env.id }, function(msg)
      read[i] = { key = triage.key_mail(ctx.account, env.messageId or msg.messageId), source = 'mail, account '
        .. ctx.account, from = sender(env), subject = env.subject, when = env.date,
        text = msg.html and (html_text(msg.html)) or msg.text or '' }
      one_done()
    end, { on_fail = one_done })
  end
end

-- follow_up(): P in a task list or its reader: tell the inbox agent something about this task, "About <task>: "
-- pasted into its prompt for you to finish; a task it doesn't have yet is handed over as p does
-- (user/messages/tasks)
function M.follow_up()
  local ctx = context()
  if not ctx or not in_todo(ctx) then return end
  local env = ctx.envelopes[1]
  if not env.messageId then return vim.notify('This message has no Message-ID to know it by', vim.log.levels.WARN) end
  ctx.envelopes, ctx.ids = { env }, { env.id }
  tasks.follow_up(triage.key_mail(ctx.account, env.messageId), sender(env) .. ', "' .. (env.subject or '') .. '"',
    function() M.hand_over(ctx) end)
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

-- save_view(): gS, the list's search saved as a view under a name it asks for, so ;@, :Mail and `inbox` open
-- it: a line added to this Mac's views_file.
function M.save_view()
  local ctx = context()
  local state = lists[ctx and ctx.list or vim.api.nvim_get_current_buf()]
  if not state then return end
  if not state.query then
    vim.notify('No search to save: search first with g/', vim.log.levels.WARN)
    return
  end
  vim.ui.input({ prompt = 'Save ' .. state.mailbox .. ' matching ' .. state.query .. ' as: ' }, function(name)
    name = name and vim.trim(name)
    if not name or name == '' then return end
    for _, v in ipairs(views({ state.account })) do
      if v[1] == name then
        vim.notify(state.account .. ' has a view named ' .. name .. ' already', vim.log.levels.ERROR)
        return
      end
    end
    if vim.fn.filereadable(views_file) == 0 then
      vim.notify('No ' .. vim.fn.fnamemodify(views_file, ':~') .. ': setup_machine makes it', vim.log.levels.ERROR)
      return
    end
    local lines = vim.fn.readfile(views_file)
    local close
    for i = #lines, 1, -1 do
      if lines[i]:match('^}%s*$') then close = i break end
    end
    if not close then
      vim.notify(vim.fn.fnamemodify(views_file, ':~') .. ' has no closing } on a line of its own', vim.log.levels.ERROR)
      return
    end
    local function quote(text) return "'" .. text:gsub('\\', '\\\\'):gsub("'", "\\'") .. "'" end
    table.insert(lines, close, string.format('  { %s, %s, %s, %s },', quote(name), quote(state.account),
      quote(state.mailbox), quote(state.query)))
    vim.fn.writefile(lines, views_file)
    vim.notify('Saved the view ' .. name .. ' (' .. vim.fn.fnamemodify(views_file, ':~') .. ')', vim.log.levels.INFO)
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
  require('user.messages.sidebar').hide()
  if #vim.api.nvim_list_tabpages() > 1 and #vim.api.nvim_tabpage_list_wins(0) == 1 then vim.cmd.tabclose() end
  if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
end

-- attachments(): saves the reader's attachments to the account's downloads-dir (~/Downloads)
function M.attachments()
  local ctx = context()
  if not ctx then return end
  run(ctx.account, { 'attachment', 'download', '-m', box(ctx.account, ctx.mailbox), ctx.ids[1] }, function(data)
    local paths = vim.tbl_map(function(a) return a.path end, data.attachments or {})
    vim.notify(#paths > 0 and 'Saved ' .. table.concat(paths, ', ') or 'No attachments', vim.log.levels.INFO)
  end)
end

-- files(): the attachments of the message the cursor is on (in the reader: the one it shows) in yazi
-- (user/messages/files), from a folder of the messages cache (user/messages/cache) that they are downloaded to the
-- first time and read from after that
function M.files()
  local ctx = context()
  if not ctx then return end
  local dir, have = cache.folder('mail', ctx.account, ctx.mailbox .. '/' .. ctx.ids[1])
  if have then return files.show(dir) end
  run(ctx.account, { 'attachment', 'download', '-m', box(ctx.account, ctx.mailbox), '-d', dir, ctx.ids[1] }, function(data)
    if #(data.attachments or {}) == 0 then return vim.notify('No attachments', vim.log.levels.INFO) end
    files.show(dir)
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

-- open_write(lines, state, split, cursor): a write buffer holding lines, in a window opened with split (an Ex
-- command), the cursor at cursor; state is its writes[] entry, and :w hands it to finish
local function open_write(lines, state, split, cursor)
  vim.cmd(split)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_win_set_buf(0, buf)
  vim.api.nvim_buf_set_name(buf, 'mail://write/' .. buf)
  vim.bo[buf].buftype = 'acwrite'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modified = false
  vim.bo[buf].filetype = 'mail'
  writes[buf] = state
  vim.api.nvim_create_autocmd('BufWipeout', { buffer = buf, callback = function() writes[buf] = nil end })
  vim.api.nvim_create_autocmd('BufWriteCmd', { buffer = buf, callback = function() M.finish(buf) end })
  vim.api.nvim_win_set_cursor(0, cursor)
end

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
  if ctx then vim.list_extend(args, { '-m', box(account, ctx.mailbox), ctx.ids[1] }) end
  if all then table.insert(args, '--all') end
  vim.list_extend(args, { '--body', '' })
  run(account, args, function(t)
    local lines = {
      'To: ' .. addresses(t.to), 'Cc: ' .. addresses(t.cc), 'Bcc: ' .. addresses(t.bcc),
      'Subject: ' .. (t.subject or ''), 'Attach: ', '',
    }
    local body = vim.split(((t.body or ''):gsub('\n+$', '')), '\n', { plain = true })
    -- a reply or forward: a line to write on, then one between it and the quote; a reply to a task the inbox
    -- agent drafted an answer to starts from the draft (user/messages/tasks)
    local env = ctx and ctx.envelopes[1]
    local draft = kind == 'reply' and env and env.messageId and tasks.draft(triage.key_mail(account, env.messageId))
    if draft then
      vim.list_extend(lines, vim.split(draft, '\n', { plain = true }))
      table.insert(lines, '')
    elseif kind ~= 'compose' then
      vim.list_extend(lines, { '', '' })
    end
    vim.list_extend(lines, body)
    open_write(lines, { kind = kind, account = account, mailbox = ctx and ctx.mailbox, id = ctx and ctx.ids[1],
      list = ctx and ctx.list }, ctx and 'belowright split' or 'tabnew', kind == 'reply' and { 7, 0 } or { 1, #lines[1] })
  end)
end

-- edit(list, env): a saved draft of the list's mailbox in a write buffer, its attachments saved to a directory
-- of nvim's temp directory as Attach lines. :w sends it or saves it again, the old draft then going to the trash.
function M.edit(list, env)
  local state = lists[list]
  local account, mailbox = state.account, state.mailbox
  run(account, { 'message', 'read', '-m', box(account, mailbox), env.id }, function(msg)
    local h = msg.headers or {}
    local function open(files)
      local lines = { 'To: ' .. addresses(h.to), 'Cc: ' .. addresses(h.cc), 'Bcc: ' .. addresses(h.bcc),
        'Subject: ' .. (h.subject or '') }
      for _, file in ipairs(#files > 0 and files or { '' }) do table.insert(lines, 'Attach: ' .. file) end
      table.insert(lines, '')
      local start = #lines + 1
      local body = msg.html and (html_text(msg.html)) or msg.text or ''
      vim.list_extend(lines, vim.split((body:gsub('\r\n', '\n'):gsub('\n+$', '')), '\n', { plain = true }))
      open_write(lines, { kind = 'draft', account = account, mailbox = mailbox, id = env.id, list = list,
        thread = { reply = h.inReplyTo or {}, refs = h.references or {} } }, 'belowright split', { math.min(start, #lines), 0 })
    end
    local has_files = false
    for _, p in ipairs(msg.parts or {}) do has_files = has_files or p.role == 'attachment' end
    if not has_files then return open({}) end
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    run(account, { 'attachment', 'download', '-m', box(account, mailbox), '-d', dir, env.id }, function(data)
      open(vim.tbl_map(function(a) return a.path end, data.attachments or {}))
    end)
  end)
end

-- with_thread(raw, thread): the raw message with the In-Reply-To and References of a draft's thread on top, so
-- a reply written again still answers its thread (message compose, which builds it, has no flag for them)
local function with_thread(raw, thread)
  local nl = raw:find('\r\n') and '\r\n' or '\n'
  local function ids(list) return table.concat(vim.tbl_map(function(id) return '<' .. id .. '>' end, list), ' ') end
  local head = ''
  if #thread.reply > 0 then head = head .. 'In-Reply-To: ' .. ids(thread.reply) .. nl end
  if #thread.refs > 0 then head = head .. 'References: ' .. ids(thread.refs) .. nl end
  return head .. raw
end

-- finish(buf): asks whether to send the write buffer or save it to the drafts, then hands its headers and body
-- to himalaya (message compose, or reply / forward of the message it started from, which keeps the thread and a
-- forward's attachments). A draft written again is built by message compose, given its thread's headers
-- (with_thread) and sent or saved as it is (message send / add, send leaving Bcc out of what goes out); the
-- old draft then goes to the trash. Done, the buffer closes and the list it came from reloads.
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

  local draft = state.kind == 'draft'
  local args = { 'message', draft and 'compose' or state.kind }
  if state.id and not draft then vim.list_extend(args, { '-m', box(state.account, state.mailbox), state.id, '-P', 'none' }) end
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
  if not draft then vim.list_extend(args, choice == 1 and { '--send' } or { '--save', 'drafts' }) end
  local function done()
    vim.fn.delete(body_file)
    -- on a store a sent message or a draft is only queued until a sync delivers it, so the sync is run now and
    -- the message says which it was
    if stores[state.account] then
      sync.now(state.account, function(ok)
        vim.notify(ok and (choice == 1 and 'Sent' or 'Saved to the drafts') or
          (choice == 1 and 'Queued, sent with the next sync' or 'Queued, saved to the drafts with the next sync'),
          ok and vim.log.levels.INFO or vim.log.levels.WARN)
      end)
    else
      vim.notify(choice == 1 and 'Sent' or 'Saved to the drafts', vim.log.levels.INFO)
    end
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
  end
  if not draft then return run(state.account, args, done) end
  run(state.account, args, function(raw)
    local put = choice == 1 and { 'message', 'send' } or { 'message', 'add', '-m', box(state.account, state.mailbox), '-f', 'seen', '-f', 'draft' }
    run(state.account, put, function()
      -- sent or saved anew: the old draft goes, and the buffer closes even if that fails
      run(state.account, { 'message', 'delete', '-m', box(state.account, state.mailbox), state.id }, done, { quiet = true, on_fail = done })
    end, { stdin = with_thread(raw, state.thread) })
  end, { raw = true })
end

-- pick_mailbox([title, on_pick, account]): the mailboxes of every account (or of one) in a picker, as
-- "account  mailbox", each account's inbox first; Enter opens the one picked as a list, or calls
-- on_pick(account, mailbox). Opening (no on_pick), the saved views come first, as "★ account  view". The
-- accounts are asked at the same time.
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
        if not on_pick then
          for _, v in ipairs(views(names)) do
            table.insert(picked, { v[2], v[3], v[4], v[5] })
            table.insert(entries, string.format('%d\t★ %s  %s', #picked, v[2], v[1]))
          end
        end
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
              if p then (on_pick or M.open)(p[1], p[2], p[3], p[4]) end
            end,
          },
        }))
      end
      run(name, { 'mailbox', 'list' }, done, { quiet = true, on_fail = function() done({}) end })
    end
  end
  if account then show({ account }) else M.accounts(show) end
end

-- The sidebar's provider (user/messages/sidebar): this Mac's views, then one section per account with its
-- mailboxes, each with its unread count when himalaya has told it.

-- boxes[account] = { names, unread, at, asking, counting, failed }: the account's mailboxes in order (the inbox
-- first), unread[lower-case name] the unread count of each, at when the counts were asked last
local boxes = {}
local counts_every = 60

local function box_of(account)
  boxes[account] = boxes[account] or { unread = {} }
  return boxes[account]
end

-- ask_counts(account[, force]): `mailbox list --counts`, unless asked less than a minute ago (force: R)
local function ask_counts(account, force)
  local b = box_of(account)
  -- a store's counts are a file read, so no wait between them
  if b.counting or (not force and not stores[account] and os.time() - (b.at or 0) < counts_every) then return end
  b.counting, b.at = true, os.time()
  run(account, { 'mailbox', 'list', '--counts' }, function(data)
    b.counting, b.failed = false, nil
    b.unread = {}
    learn(account, data.mailboxes)
    for _, mb in ipairs(data.mailboxes or {}) do
      b.unread[(mb.name or ''):lower()] = tonumber(mb.unread) or 0
      if mb.id then b.unread[mb.id:lower()] = tonumber(mb.unread) or 0 end
    end
    sidebar.refresh()
  end, { quiet = true, on_fail = function()
    b.counting = false
    sidebar.refresh()
  end })
end

-- ask_names(account): the account's mailboxes, at once, then their counts
local function ask_names(account)
  local b = box_of(account)
  if b.asking or b.names then return end
  b.asking = true
  run(account, { 'mailbox', 'list' }, function(data)
    b.asking, b.names = false, {}
    learn(account, data.mailboxes)
    for _, mb in ipairs(data.mailboxes or {}) do
      if mb.role == 'inbox' then table.insert(b.names, 1, mb.name) else table.insert(b.names, mb.name) end
    end
    sidebar.refresh()
    ask_counts(account, true)
  end, { quiet = true, on_fail = function()
    b.asking, b.failed = false, true
    sidebar.refresh()
  end })
end

-- tab_list(): the list shown in this tab: its buffer, state and window
local function tab_list()
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local buf = vim.api.nvim_win_get_buf(w)
    if lists[buf] then return buf, lists[buf], w end
  end
end

local function sidebar_accounts()
  local _, cur = tab_list()
  return account_names or (cur and { cur.account }) or {}
end

function sidebar.refresh() require('user.messages.sidebar').refresh('mail') end

-- show([toggle]): the sidebar in this tab, shown when the tab opens a list; ,e toggles it
function sidebar.show(toggle)
  local bars = require('user.messages.sidebar')
  if toggle then bars.toggle('mail', sidebar) else bars.show('mail', sidebar) end
  if bars.shown('mail') then
    for _, account in ipairs(sidebar_accounts()) do ask_names(account) end
  end
end

-- listed(account): a list of the account reloaded: its counts may have changed
function sidebar.listed(account)
  if not require('user.messages.sidebar').shown('mail') then return end
  sidebar.refresh()
  if box_of(account).names then ask_counts(account) end
end

function sidebar.title() return 'Mail' end

function sidebar.sections()
  local _, cur = tab_list()
  local names = sidebar_accounts()
  local out = {}
  local function same(account, a, b) return box(account, a or ''):lower() == box(account, b or ''):lower() end
  local entries = {}
  for _, v in ipairs(views(names)) do
    local count = (v[4] or ''):match('^%s*is:unread%s*$') and box_of(v[2]).unread[box(v[2], v[3] or ''):lower()] or box_of(v[2]).unread[(v[3] or ''):lower()] or nil
    table.insert(entries, { id = 'view\0' .. v[2] .. '\0' .. v[1], text = #names > 1 and (v[2] .. '  ' .. v[1]) or v[1],
      badge = count and count > 0 and tostring(count) or nil, unread = count ~= nil and count > 0,
      open = function() M.open(v[2], v[3], v[4], v[5]) end,
      current = cur ~= nil and cur.account == v[2] and same(v[2], cur.mailbox, v[3]) and cur.query == v[4] and
        (cur.triage or false) == (v[5] == 'triage') })
  end
  table.insert(out, { name = 'Views', entries = entries })
  for _, account in ipairs(names) do
    local b = box_of(account)
    local section = { name = account, entries = {},
      note = not b.names and (b.failed and 'not loaded: R tries again' or 'loading…') or nil }
    for _, box in ipairs(b.names or {}) do
      local count = b.unread[box:lower()]
      table.insert(section.entries, { id = 'box\0' .. account .. '\0' .. box, text = box,
        badge = count and count > 0 and tostring(count) or nil, unread = count ~= nil and count > 0,
        open = function() M.open(account, box) end,
        current = cur ~= nil and cur.account == account and same(account, cur.mailbox, box) and not cur.query })
    end
    table.insert(out, section)
  end
  return out
end

-- reload(): R in the sidebar: the names (when not known) and the counts again
function sidebar.reload()
  for _, account in ipairs(sidebar_accounts()) do
    local b = box_of(account)
    if b.names then ask_counts(account, true) else ask_names(account) end
  end
end

-- close(): q in the sidebar: the tab's list closes, and the tab with it
function sidebar.close()
  local _, _, win = tab_list()
  if not win then return end
  vim.api.nvim_set_current_win(win)
  M.close()
end

-- sidebar(): ,e in a list or reader: shows the sidebar and moves into it, or hides it
function M.sidebar() sidebar.show(true) end

-- The neverest sync of the accounts that read a store (docs/neverest.md): states[account] = { running, again,
-- timer, error }: running while neverest does, again when another was asked meanwhile, error the last message
-- shown (the same one isn't shown every minute).
local states = {}
local warned = false

local function state_of(account)
  states[account] = states[account] or {}
  return states[account]
end

-- shown(buf): whether a window shows the list; a hidden one (bufhidden=hide) is neither synced for nor reloaded,
-- only marked stale and read again when it is shown (BufWinEnter, in M.open)
local function shown(buf) return #vim.fn.win_findbuf(buf) > 0 end

-- sync.reload(buf): a background reload of a list that keeps the cursor on the message it was on (by id). A
-- list that is hidden, or has actions in flight (their reload follows), or is in visual mode (the lines would
-- move under the selection), or is being reloaded already, is marked stale instead: it is read again when that
-- is over (M.reload's end, the end of the visual mode, BufWinEnter, the minute tick).
local visual_waits = {}
function sync.reload(buf)
  local state = lists[buf]
  if not state then return end
  local visual = vim.api.nvim_get_current_buf() == buf and vim.fn.mode():match('^[vV\22]')
  if not shown(buf) or state.loading or (inflight[buf] or 0) > 0 or visual then
    state.stale = true
    if visual and not visual_waits[buf] then
      visual_waits[buf] = true
      vim.api.nvim_create_autocmd('ModeChanged', { pattern = '[vV\22]*:*', once = true, callback = function()
        visual_waits[buf] = nil
        vim.schedule(function() if lists[buf] and lists[buf].stale then sync.reload(buf) end end)
      end })
    end
    return
  end
  state.stale = nil
  local want = {}
  for _, w in ipairs(vim.fn.win_findbuf(buf)) do
    local env = state.envelopes[vim.api.nvim_win_get_cursor(w)[1]]
    want[w] = env and env.id
  end
  M.reload(buf, nil, function()
    for w, id in pairs(want) do
      if id and vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_buf(w) == buf then
        for i, env in ipairs(state.envelopes) do
          if env.id == id then pcall(vim.api.nvim_win_set_cursor, w, { i, 0 }) end
        end
      end
    end
  end, true)
end

-- nonempty(x): a decoded JSON array or object with something in it
local function nonempty(x) return type(x) == 'table' and next(x) ~= nil end

-- sync_message(data, res): why a sync didn't go through, as one line: neverest's own error (`--json` prints it on
-- stdout, for the account or the run), else the first item error's kind, else the last line it printed
local function sync_message(data, res)
  local a = data and data.accounts and data.accounts[1]
  if a and a.error then return a.error end
  if data and data.error then return data.error end
  local e = a and a.report and a.report.errors and a.report.errors[1]
  if e then return e.kind or vim.inspect(e) end
  return vim.trim(res.stderr or ''):match('[^\n]*$') or ''
end

-- sync.now(account[, on_done]): `neverest sync -a <account> --json` in the background; on_done(ok) is called when
-- a sync that started after this call has ended (ok: it reconciled). Never two at once for an account: one asked
-- meanwhile runs after, and serves the callbacks given meanwhile. Exit codes (neverest sync --help):
--   0, 3  reconciled; 3 left something waiting (a conflict, a parked send or queue row), warned once
--   4     could not do it all: another run (or nvim) holds the store (retried by the next tick, quiet), or the
--         server can't be reached (one warning)
--   1, 2  failed: the error line is shown, once
-- A sync that changed something (hunks in the report's itemPatch or collectionPatch, or what it drained from
-- the queue) reloads the account's lists and the sidebar's counts.
function sync.now(account, on_done)
  local s = state_of(account)
  s.pending = s.pending or {}
  if on_done then table.insert(s.pending, on_done) end
  if s.running then
    s.again = true
    return
  end
  local waiters = s.pending
  s.pending = {}
  local function finish(ok)
    for _, cb in ipairs(waiters) do cb(ok) end
    if s.again then
      s.again = false
      sync.now(account)
    end
  end
  if vim.fn.executable('neverest') == 0 then
    if not warned then
      warned = true
      vim.notify('neverest is not installed: mail is read from the store but not synced (Brewfile, docs/neverest.md)',
        vim.log.levels.WARN)
    end
    return finish(false)
  end
  s.running = true
  vim.system({ 'neverest', 'sync', '-a', account, '--json' }, { text = true }, function(res)
    vim.schedule(function()
      s.running = false
      local key = 'mail:' .. account .. ':sync'
      local decoded, data = pcall(vim.json.decode, (res.stdout or '') ~= '' and res.stdout or 'null',
        { luanil = { object = true, array = true } })
      if not decoded or type(data) ~= 'table' then data = nil end
      local acc = data and data.accounts and data.accounts[1]
      local function warn_once(msg, level)
        if s.error ~= msg then
          s.error = msg
          vim.notify('neverest (' .. account .. '): ' .. msg, level)
        end
        look.failed(key, msg)
      end
      if res.code == 0 or res.code == 3 then
        if res.code == 0 then s.error = nil end
        if res.code == 3 then
          warn_once('reconciled, but something is left waiting (neverest conflict list, himalaya pimdir queue list)',
            vim.log.levels.WARN)
        else
          look.failed(key)
        end
        local report = acc and acc.report
        local changed
        if report then
          changed = nonempty(report.itemPatch) or nonempty(report.collectionPatch) or nonempty(report.drained)
        else
          changed = (tonumber(((res.stdout or '') .. (res.stderr or '')):match('synchronized: (%d+) hunk')) or 0) > 0
        end
        if changed then
          for buf, st in pairs(lists) do
            if st.account == account then sync.reload(buf) end
          end
          if boxes[account] and boxes[account].names and require('user.messages.sidebar').shown('mail') then
            ask_counts(account, true)
          end
        end
        return finish(true)
      end
      if res.code == 4 then
        -- busy: the store is held by another run (a sync by hand, a second nvim); quiet, the next tick tries again
        if not ((acc and acc.busy) or (data and data.busy)) then
          warn_once(sync_message(data, res) ~= '' and sync_message(data, res) or 'could not sync (offline?)',
            vim.log.levels.WARN)
        end
        return finish(false)
      end
      local msg = sync_message(data, res)
      warn_once(msg ~= '' and msg or ('exit ' .. res.code), vim.log.levels.ERROR)
      finish(false)
    end)
  end)
end

-- sync.later(account): a sync about a second from now (each call pushes it back, so a run of actions is one
-- sync), after something changed that the server doesn't know yet; nothing for an account not on a store.
-- A move or a flag shows in the store at once; a created message (sent, saved to the drafts) has no id until a
-- sync, which finish asks for with sync.now.
function sync.later(account)
  if not stores[account] then return end
  local s = state_of(account)
  s.timer = s.timer or vim.uv.new_timer()
  s.timer:stop()
  s.timer:start(1000, 0, vim.schedule_wrap(function() sync.now(account) end))
end

-- sync.start(): the minute timer, running while a list of a store account is shown: it syncs each such account
-- (the first time at once) and reloads a list left stale; it stops itself when no such list is shown (a hidden
-- one starts it again when it's shown)
function sync.start()
  if ticker then return end
  ticker = vim.uv.new_timer()
  ticker:start(0, 60000, vim.schedule_wrap(function()
    local open = {}
    for buf, st in pairs(lists) do
      if stores[st.account] and shown(buf) then
        open[st.account] = true
        if st.stale then sync.reload(buf) end
      end
    end
    if next(open) == nil then
      ticker:stop()
      ticker:close()
      ticker = nil
      return
    end
    for account in pairs(open) do sync.now(account) end
  end))
end

-- a reader that changed width lays its message out again for it, the cursor where it was
vim.api.nvim_create_autocmd('WinResized', { group = vim.api.nvim_create_augroup('user.himalaya.resize', { clear = true }),
  callback = function()
    for _, win in ipairs(vim.v.event.windows or {}) do
      local buf = vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win)
      if buf and readers[buf] and readers[buf].msg then draw(buf, true) end
    end
  end })

return M
