-- Mail in nvim over the himalaya CLI (docs/himalaya.md): a list of a mailbox, a message to read below it and a
-- buffer to write in, all three from `himalaya --json`, so whatever accounts config/himalaya/config.toml and
-- ~/.himalayarc set up (Gmail and Posteo over IMAP and SMTP here) are what nvim shows. Each list belongs to one
-- account and everything done from it (reading, writing, moving) goes through that account (`-a`). Used by user/himalaya/keymaps (the
-- keys, which call the M. functions below) and user/himalaya/config (:Mail). Relies on `himalaya` 3 on PATH and
-- the JSON its commands print; pandoc (with config/himalaya/html.lua) turns an HTML body into
-- Markdown, macOS's textutil into text when pandoc is missing, and the reader lays it out itself
-- (user/messages/markdown and user/messages/wrap, as Slack's reader does); the rest is plain Lua.
--
-- Each list asks himalaya again (R, and every 5 minutes while it is on screen); what it showed last is kept in
-- the messages cache (user/messages/cache, tool 'mail': `list:<mailbox>:<full search>` the first page's envelopes,
-- `visit:list:…` the newest mail it had shown, `boxes` the sidebar's mailboxes and counts, `senders` its
-- senders, `me` the account's address), so a list opens with its last answer at once; a message's text is kept in memory only (msgs).
-- A list's lines are rows of one or more envelopes (arrange: threads, runs of one sender's mails; za opens
-- one). u takes the last action back (undos). Opening a message marks nothing: it stays
-- unread until e (read), s (starred and read) or U (unread) says what was done with it. An action (mark, star,
-- move, delete) is done in the list and the reader first, which show the next message at once (but e and s: it stays), and then asked of
-- himalaya; if that fails, the list is reloaded and the error shown. Writing is a buffer of headers and a body; :w asks whether to send it or save it to the drafts, and
-- himalaya builds the message (encoding, threading headers, the answered flag, a forward's attachments). Enter
-- in the drafts writes a saved draft again; an action on the message being read goes on to the next one, except e and s. A
-- view (this Mac's ~/.config/dotfiles/himalaya-views.lua) is a mailbox opened with a search; gS saves what the
-- list shows as one. A view's fifth field 'triage' or 'todo' says which one is the triage list and the todo
-- list (the sidebar's Triage section). A line of that file whose mailbox is '*' is a filter instead: a search
-- switched on and off in the sidebar and added to every list's own search but a task list's (full, below), the
-- set that is on kept per account while nvim runs.
--
-- A sidebar on the left of the tab (user/messages/sidebar) lists, top to bottom, the Filters (the '*' lines, each
-- a switch), a Triage section per account (what inbox_triage left, counted by group from the triage view's list
-- in memory or in the cache, and the todo view), the Views (the other views), a Senders section per account and each
-- account's mailboxes with their unread counts: the names from `mailbox list` at once, the counts from `mailbox
-- list --counts` (one IMAP STATUS per mailbox, so slow) in the background, when the sidebar opens, on R there,
-- and after a list reloads, at most once a minute per account (a store's counts: whenever a sync changed
-- something). The Senders are the inbox's newest 200 envelopes tallied by sender (user/himalaya/senders), asked
-- at the same moments but at most every 5 minutes, kept in the cache as `senders` (each mail's sender, date and
-- flags, so the tally can follow the filters); Enter on one opens a sender list, the inbox searched
-- from:<address> and grouped by the kind of mail (senders.types). The same 200 mails make the Set aside
-- section: how many unread are Feed and how many Paper trail (senders.kind, with this Mac's overrides by sender
-- in ~/.config/dotfiles/mail-kinds.lua, which M's picker adds to); Enter lists them from those 200 (aside), the
-- Feed grouped by sender. The inbox's own lists leave both piles out (sets_aside), their bar saying how many.
--
-- Alerts (user/messages/alerts): each Senders' listing settles what was alerted and, in the nvim that watches
-- (user/messages/watch), offers the unread mail a person sent to your address (alert_mail); alerts_scan asks for
-- that listing every 5 minutes there, open_message is a notification's click; e settles the mails it read.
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
local waiting = require('user.messages.waiting')
-- who sent a mail and what its subject says (user/himalaya/senders), used throughout as if they were local
local senders = require('user.himalaya.senders')
local has_flag, automated, sender_name = senders.has_flag, senders.automated, senders.sender_name
local subject_key, run_subject = senders.subject_key, senders.run_subject
-- the filters' searches and tests (user/himalaya/filters); stamp reads himalaya's dates
local filters = require('user.himalaya.filters')
local stamp = filters.stamp

-- lists[buf] = { account, mailbox, page, query, kind, envelopes, reader, drafts, loading, stayed }: a list buffer's state; kind
-- is 'triage' (grouped by triage's suggestions), 'sender' (one sender's mail grouped by type), 'feed' (the inbox's
-- Feed, grouped by sender), 'paper' (its Paper trail), 'waiting' (your sent mail nobody answered) or nil (see switch),
-- groups the triage or sender list's groups (render); reader is its reader, stayed the message e or s took out of the list while the reader stayed on it (act), want_group the
-- triage group the cursor goes to once the list has rows (go_group), loading true while himalaya is asked (reload), drafts true when the mailbox is the account's drafts (Enter writes a message there instead of reading it)
-- readers[buf] = { list, id, envs, got, open, quotes, links, ranges, quote_at, quote_first, earlier }: a reader
-- buffer's state, list being the list it was opened from, id the mail it was opened on, envs the mails it shows
-- (a thread's, oldest first: thread_of; else that one), got[id] each as himalaya read it (laid out again on a
-- resize, else from msgs), open[id] the mails shown whole and quotes[key] the quoted parts opened (za), the rest
-- as layout put them: links ({ line, from, to, url }, for gx), each mail's lines, the quoted parts' lines and
-- the line of `┆ … earlier`
-- writes[buf] = { kind, account, mailbox, id, list, thread }: a write buffer's state, kind being compose, reply,
-- forward or draft (a saved draft written again: id is the draft, thread its In-Reply-To and References)
local lists, readers, writes = {}, {}, {}

-- sidebar: the sidebar's provider (user/messages/sidebar), made at the end, once views and open exist
local sidebar = {}
-- aside: the Feed and Paper trail lists (kind 'feed', 'paper'), made from the Senders' listing (functions at the
-- end, next to it)
local aside = { name = { feed = 'Feed', paper = 'Paper trail' } }
-- waits[account]: who is waiting on you (user/messages/waiting), and the waiting list (kind 'waiting', of the
-- sent mailbox): functions at the end, next to the Senders' listing
local waits = {}
local waiting_rows, waiting_reload, render_waiting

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
-- after a failure is shown (with its message); opts.silent shows no failure (a background ask: the status line
-- still says it); opts.relearn is for a list's reload on a store: a mailbox-not-found
-- the first time for an account (its ids weren't learned, a `mailbox list` at start failed) learns the ids again
-- and calls opts.relearned() instead of showing the error; opts.stdin is given to the command; opts.raw runs it without --json and calls
-- on_done(stdout), for `message compose` printing the message it built. A command that failed to get the
-- login's token (`Secret command error`: the token ran out and several commands renewed it at once) is run
-- again once, a second or two later.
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
        -- several commands started together each ask for the login's token; when it has just run out they renew
        -- it at the same time and all but one fail. Once is tried again, a moment later, before it is an error.
        if msg:find('Secret command error', 1, true) and not opts.again then
          return vim.defer_fn(function() run(account, args, on_done, vim.tbl_extend('force', opts, { again = true, quiet = true })) end,
            1500 + math.random(0, 1000))
        end
        if opts.relearn and stores[account] and not relearned[account] and msg:find('mailbox-not-found', 1, true) then
          relearned[account] = true
          return run(account, { 'mailbox', 'list' }, function(d)
            learn(account, d.mailboxes)
            opts.relearned()
          end, { quiet = true, on_fail = opts.on_fail })
        end
        if not opts.silent then
          vim.notify('himalaya' .. (account and ' (' .. account .. ')' or '') .. ': ' .. msg, vim.log.levels.ERROR)
        end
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

-- unseen(text): text without the characters that take no room and that nvim would draw as <200b>: zero-width
-- spaces and non-joiners, the byte-order mark, the combining grapheme joiner and soft hyphens, which
-- newsletters pad their preview lines with (the zero-width joiner stays: emoji are built with it)
local function unseen(text)
  return (text:gsub('\226\128[\139\140]', ''):gsub('\239\187\191', ''):gsub('\205\143', ''):gsub('\194\173', ''))
end

-- parse_address(text): one address of a header as { name, email }: Name <ada@example.com>, "Name" <…> or a bare one
local function parse_address(text)
  local name, email = text:match('^"?(.-)"?%s*<([^>]+)>$')
  if email then return { name = name ~= '' and name or nil, email = email } end
  return { email = text }
end

-- addresses(list): the addresses as a To:, Cc: or Bcc: line holds them (senders.address)
local function addresses(list) return table.concat(vim.tbl_map(senders.address, list or {}), ', ') end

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

-- me[account] = the account's own address, lower case (false while it isn't known): what `message compose` puts
-- in From. Kept in the messages cache, so the first list of an nvim has it at once, and asked once per nvim.
local me = {}
local render

-- ask_me(account[, on_done]): finds out the account's address, then draws the account's lists again; on_done()
-- once it is known (at once when it was kept) or the ask is over
local function ask_me(account, on_done)
  local function known()
    if on_done then on_done() end
    on_done = nil
  end
  if me[account] ~= nil then return known() end
  me[account] = cache.get('mail', account, 'me') or false
  if me[account] then known() end
  run(account, { 'message', 'compose', '--body', '' }, function(t)
    local from = type(t.from) == 'table' and (t.from.email or (t.from[1] and t.from[1].email)) or nil
    if not from or from:lower() == me[account] then return known() end
    me[account] = from:lower()
    cache.put('mail', account, 'me', me[account])
    for buf, st in pairs(lists) do
      if st.account == account and vim.api.nvim_buf_is_valid(buf) then render(buf) end
    end
    known()
  end, { quiet = true, on_fail = known })
end

local function mine(account, a) return a ~= nil and me[account] and (a.email or ''):lower() == me[account] end

-- kind_of(account, env, over): senders.kind knowing the account's own address, so a reply to you is never set aside
local function kind_of(account, env, over)
  return senders.kind(env, over, function(a) return mine(account, a) end)
end

-- to_me(account, env): the mail names the account's own address in To (not a group's, which a list expands)
local function to_me(account, env)
  for _, a in ipairs(env.to or {}) do
    if mine(account, a) then return true end
  end
  return false
end

local function refs_of(env)
  local r = env.inReplyTo
  return type(r) == 'table' and r or (type(r) == 'string' and r ~= '' and { r } or {})
end

-- newest_first(envs): the envelopes sorted by date in place, newest first, those of one date in the order they
-- came; returns at[env] = { time, place } for the caller's use
local function newest_first(envs)
  local at = {}
  for i, e in ipairs(envs) do at[e] = { stamp(e.date) or 0, i } end
  table.sort(envs, function(a, b)
    if at[a][1] ~= at[b][1] then return at[a][1] > at[b][1] end
    return at[a][2] < at[b][2]
  end)
  return at
end

-- arrange(state): orders state.envelopes for the list and says what each line is, state.rows[line] = { from, to,
-- group, member }: the envelopes from..to of state.envelopes, more than one for a group shown folded. The
-- newest comes first; the mails of a thread (one answers another on the page, or they share a subject and one
-- is a reply) stand together where its newest is, and so do three or more mails of one day from a sender that
-- only sends (a run). A group is one line until za opens it (state.open[group.key]), then a line per mail,
-- member counting them. A triage or sender list (state.kind) keeps the order render gave it, a line per mail.
local function arrange(state)
  local envs, rows = state.envelopes, {}
  state.rows = rows
  if state.kind then
    for i = 1, #envs do rows[i] = { from = i, to = i } end
    return
  end
  local at = newest_first(envs)
  -- threads: a union of the mails that answer one another, and of those with one subject when one is a reply
  local parent, by_mid, by_subject = {}, {}, {}
  local function find(x)
    while parent[x] ~= x do
      parent[x] = parent[parent[x]]
      x = parent[x]
    end
    return x
  end
  local function union(a, b)
    a, b = find(a), find(b)
    if a ~= b then parent[math.max(a, b)] = math.min(a, b) end
  end
  for i, e in ipairs(envs) do
    parent[i] = i
    if e.messageId then by_mid[e.messageId] = i end
  end
  for i, e in ipairs(envs) do
    local refs = refs_of(e)
    for _, r in ipairs(refs) do
      if by_mid[r] then union(by_mid[r], i) end
    end
    local key, reply = subject_key(e.subject)
    if #key >= 4 then
      local s = by_subject[key] or { members = {}, reply = false }
      by_subject[key] = s
      table.insert(s.members, i)
      s.reply = s.reply or reply or #refs > 0
    end
  end
  for _, s in pairs(by_subject) do
    if s.reply then
      for k = 2, #s.members do union(s.members[1], s.members[k]) end
    end
  end
  local groups, of = {}, {}
  for i in ipairs(envs) do
    local root = find(i)
    groups[root] = groups[root] or { kind = 'thread', members = {} }
    table.insert(groups[root].members, i)
  end
  for root, g in pairs(groups) do
    if #g.members > 1 then
      g.key = 't:' .. (subject_key(envs[root].subject))
      for _, i in ipairs(g.members) do of[i] = g end
    end
  end
  -- runs: the mails left, by sender and day
  local runs = {}
  for i, e in ipairs(envs) do
    local email = e.from and e.from[1] and e.from[1].email
    if not of[i] and automated(email) then
      local key = 'r:' .. email:lower() .. ':' .. os.date('%Y-%m-%d', at[e][1])
      runs[key] = runs[key] or { kind = 'run', key = key, members = {} }
      table.insert(runs[key].members, i)
    end
  end
  for _, g in pairs(runs) do
    if #g.members >= 3 then
      for _, i in ipairs(g.members) do of[i] = g end
    end
  end
  local out, placed = {}, {}
  for i, e in ipairs(envs) do
    local g = of[i]
    if not g then
      table.insert(out, e)
      table.insert(rows, { from = #out, to = #out })
    elseif not placed[g] then
      placed[g] = true
      g.n = #g.members
      local first = #out + 1
      for _, m in ipairs(g.members) do table.insert(out, envs[m]) end
      if state.open and state.open[g.key] then
        for k = 1, g.n do table.insert(rows, { from = first + k - 1, to = first + k - 1, group = g, member = k }) end
      else
        table.insert(rows, { from = first, to = #out, group = g })
      end
    end
  end
  state.envelopes = out
end

-- line_of(state, index): the line of the list that shows state.envelopes[index]
local function line_of(state, index)
  for l, row in ipairs(state.rows or {}) do
    if index >= row.from and index <= row.to then return l end
  end
  return index
end

-- A list is a place and the filters that are on. The place is the mailbox, state.query (its own search: a
-- sender's from:, a view's search, what g/ typed) and state.kind; the filters are the views file's lines with
-- mailbox '*' (user/himalaya/filters), switched on and off in the sidebar. What the list asks himalaya, and so
-- its cache key, is full(state): the place's search with the on filters' terms. What a key does to a mail (e
-- finishing a task, ,n, p) and which sidebar entry is the current one go by the place; whether a row leaves
-- the list after e, s or U goes by the full search.
-- on[account] = { [name] = true }: the account's filters that are on, shared by the tabs, kept while nvim runs;
-- a name the views file no longer has is ignored
local on = {}
local views
-- overrides(): this Mac's piles by sender (kinds_file, at the end with the Feed and Paper trail lists)
local overrides

-- filters_of(account): the account's filters, { name, account, '*', search }, in the views file's order
local function filters_of(account) return (filters.split(views({ account }))) end

-- on_filters(account): those of the account's filters that are on
local function on_filters(account)
  local set, out = on[account] or {}, {}
  for _, f in ipairs(filters_of(account)) do
    if set[f[1]] then table.insert(out, f) end
  end
  return out
end

-- takes_filters(state): whether the filters apply to the list: not to a task list (its place searched with
-- is:flagged: the todo view, starred), whose tasks an unread switch would hide
local function takes_filters(state) return not (state.query or ''):match('is:flagged') end

-- full(state): the search the list asks himalaya (nil: all of the mailbox): state.query with the terms of the
-- on filters, a term it has already not added twice; state.query alone where the filters don't apply or for
-- state.bare (a made-up state that names a list without filters)
local function full(state)
  if state.bare or not takes_filters(state) then return state.query end
  local terms = vim.tbl_map(function(f) return f[4] end, on_filters(state.account))
  if #terms == 0 then return state.query end
  return filters.compose(state.query, terms)
end

-- sets_aside(state): whether the list leaves out the Feed and the Paper trail (senders.kind): the inbox's own
-- lists, as filters.sets_aside says (state.view is the search M.open was given: a view's)
local function sets_aside(state)
  return filters.sets_aside({ inbox = box(state.account, state.mailbox):lower() == box(state.account, 'inbox'):lower(),
    kind = state.kind, query = state.query, view = state.view })
end

-- list_key(state): the list's name in the messages cache: its mailbox and full search (a sender list shares it
-- with the same from: search, the mails being the same)
local function list_key(state)
  local kind = state.kind
  return 'list:' .. box(state.account, state.mailbox):lower() .. ':' .. (full(state) or '') ..
      ((kind == 'triage' or kind == 'feed' or kind == 'paper' or kind == 'waiting') and (':' .. kind) or '')
end

-- sender_of(state): the address a sender list is of (its search's from:), nil for any other list
local function sender_of(state)
  return state.kind == 'sender' and (state.query or ''):match('from:(%S+)') or nil
end

-- go_group(buf): the cursor of the windows showing a triage list to the first row of the group the sidebar's
-- entry asked for (state.want_group), once the list has groups; then the wish is spent
local function go_group(buf)
  local state = lists[buf]
  if not (state and state.want_group and state.groups and #state.groups > 0) then return end
  for _, g in ipairs(state.groups) do
    if g.kind == state.want_group and g.from <= vim.api.nvim_buf_line_count(buf) then
      for _, w in ipairs(vim.fn.win_findbuf(buf)) do vim.api.nvim_win_set_cursor(w, { g.from, 0 }) end
    end
  end
  state.want_group = nil
end

-- render(buf): writes a list buffer's rows (arrange), one line each: a gutter of 4 columns with • unread (bold;
-- in the mentions' colour when a person wrote to you by address), * flagged and  attachment (a paperclip, Nerd
-- Font; quiet) in the first three, the time (ending at column 9 as in Slack's list), the sender (sender_name, 16
-- columns, with an avatar; your own mail says who it went to) and the subject. A folded group is one row, any
-- unread mail in it making it unread: a thread with ↳ and how many at the end of the sender's column and its
-- newest mail's sender and subject, a run with × and how many and the subject its mails share (run_subject);
-- opened (za), its first row has ▾ and the count there, the others ┆. A sender that only sends (automated) has
-- the whole row quiet, the • still bold. Where a mailbox's days mostly have one message (look.dated) the day
-- goes in the row after the marks, `•* Thu 27 Nov 14:02  ` (left out where the row above has it; four columns
-- wider than Slack's, which has no marks there), else each day has a line above its first message
-- (user/messages/look). A line `▲ new since …` goes under the mails that came since the list was last opened
-- (state.since). Columns are computed from the line, as • and  take 3 bytes.
-- A triage or sender list (state.kind) has a line per mail, in groups with a heading each (triage.mark), the day
-- always in the row and no new line: a triage list grouped by suggestion (triage.order), each row's reason at
-- its end; a sender list grouped by type (senders.types), without the sender's column, the bar saying whose.
function render(buf)
  local state = lists[buf]
  if state.kind == 'waiting' then return render_waiting(buf) end
  local lines, rows, stamps = {}, {}, {}
  -- the inbox's own lists leave the Feed and Paper trail out (a reload or aside.changed brings back a mail an
  -- override puts in the inbox again)
  if sets_aside(state) then
    local over = overrides()
    state.envelopes = vim.tbl_filter(function(e) return not kind_of(state.account, e, over) end, state.envelopes)
  end
  local function key(env) return triage.key_mail(state.account, env.messageId) end
  local sender = sender_of(state)
  -- a list whose rows are all one sender's, or grouped under a heading naming the sender, has no sender column
  local nameless = sender ~= nil or state.kind == 'feed'
  if state.kind == 'triage' then
    state.groups = triage.order(state.envelopes, key)
  elseif state.kind == 'sender' then
    newest_first(state.envelopes)
    state.groups = senders.types(state.envelopes)
  elseif state.kind == 'feed' then
    newest_first(state.envelopes)
    state.groups = senders.by_sender(state.envelopes)
  elseif state.kind == 'paper' then
    newest_first(state.envelopes)
    state.groups = nil
  else
    state.groups = nil
  end
  arrange(state)
  local envs = state.envelopes
  for l, row in ipairs(state.rows) do stamps[l] = stamp(envs[row.from].date) end
  local dated = state.kind ~= nil or look.dated(stamps, #state.rows)
  local todo = (state.query or ''):match('is:flagged')
  local last_day, new_line
  for l, row in ipairs(state.rows) do
    local env, g = envs[row.from], row.group
    local folded = g ~= nil and row.to > row.from
    local unread, flagged, attached, direct = false, false, false, false
    for i = row.from, row.to do
      local e = envs[i]
      local from = e.from and e.from[1]
      local new = not has_flag(e, 'seen')
      unread, flagged, attached = unread or new, flagged or has_flag(e, 'flagged'), attached or e.hasAttachment
      direct = direct or (new and to_me(state.account, e) and not mine(state.account, from) and
        not automated(from and from.email))
    end
    local from = env.from and env.from[1]
    local sent = mine(state.account, from) and env.to and env.to[1]
    local name = sender_name(sent or from)
    local bullet, flag, attach = unread and '•' or ' ', flagged and '*' or ' ', attached and '' or ' '
    local t = stamps[l]
    local day = t and os.date('%Y-%m-%d', t)
    local date = (dated and t and day ~= last_day) and look.day(t) or ''
    last_day = day
    local head, c0 = look.head(look.when(t), dated and date or nil, bullet .. flag .. attach)
    local name_col = #head
    local tag = folded and ((g.kind == 'run' and '×' or '↳') .. g.n) or g and (row.member == 1 and '▾' .. g.n or '┆') or nil
    local shown = (sent and 'to ' or '') .. name
    if tag then
      head = head .. fit(shown, 15 - vim.fn.strdisplaywidth(tag))
      rows[l] = { tag = #head + 1 }
      head = head .. ' ' .. tag
    else
      rows[l] = {}
      -- a sender list is all one sender's: the bar says whose, the rows leave the column out (the Feed: its
      -- headings say whose)
      if not nameless then head = head .. fit(shown, 16) end
    end
    local r = rows[l]
    r.unread, r.direct, r.quiet, r.name = unread, direct, automated(from and from.email), not nameless and name or nil
    r.bullet, r.flag, r.marks_end = #bullet, #bullet, #bullet + #flag + #attach
    r.date, r.date_end, r.name_col, r.name_end = c0, name_col - 2, name_col, #head
    local subject = folded and g.kind == 'run' and run_subject(vim.list_slice(envs, row.from, row.to)) or env.subject or ''
    local line = head .. (nameless and '' or '  ') .. subject:gsub('[\r\n]', ' ')
    local s = state.kind == 'triage' and triage.get(key(env))
    -- in a task list (is:flagged), what's kept about the task: its title, your note, the agent's draft
    local label = not s and todo and not folded and env.messageId and tasks.label(key(env)) or ''
    r.why = (s or label ~= '') and #line or nil
    if s then line = line .. '  · ' .. (s.kind == 'task' and s.title ~= '' and s.title or s.why or '') end
    if label ~= '' then line = line .. '  · ' .. label end
    table.insert(lines, line)
    -- the first row that isn't newer than the last visit, with newer ones above it, gets the new line
    if state.since and not state.kind and not new_line and l > 1 and t and t <= state.since and
        (stamps[l - 1] or 0) > state.since then
      new_line = l
    end
  end
  local search = full(state)
  if #lines == 0 then
    -- an ask that failed says why, in himalaya's words (its first line), rather than that nothing matches
    lines = { state.loading and 'Asking mail…' or state.failed and ('himalaya: ' .. state.failed) or
      search and 'No message matches ' .. search or 'No messages' }
  end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].modified = false
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  if new_line then
    vim.api.nvim_buf_set_extmark(buf, ns, new_line - 1, 0, { virt_lines_above = true, strict = false, virt_lines = { {
      { '  ▲ new since ' .. look.when(state.since, os.date('%Y-%m-%d', state.since) ~= os.date('%Y-%m-%d')) .. ' ' ..
        string.rep('─', 400), 'MailNew' } } } })
  end
  if not dated then look.days(buf, ns, stamps) end
  if state.groups then triage.mark(buf, ns, state.groups) end
  go_group(buf)
  for l0, r in ipairs(rows) do
    local l = l0 - 1
    if r.why then vim.api.nvim_buf_set_extmark(buf, ns, l, r.why, { end_col = #lines[l0], hl_group = 'MessagesQuiet', priority = 210 }) end
    -- the quiet marks: * and the paperclip (the • is the text's colour, bold)
    vim.api.nvim_buf_set_extmark(buf, ns, l, r.flag, { end_col = r.marks_end, hl_group = 'MailMarks', priority = 200 })
    vim.api.nvim_buf_set_extmark(buf, ns, l, r.date, { end_col = r.date_end, hl_group = 'MailDate' })
    if r.name then look.avatar(buf, ns, l, r.name_col, r.name, r.name_end, r.quiet) end
    if r.tag then
      vim.api.nvim_buf_set_extmark(buf, ns, l, r.tag, { end_col = r.name_end, hl_group = 'MailMarks', priority = 210 })
    end
    if r.quiet then
      vim.api.nvim_buf_set_extmark(buf, ns, l, r.name_end, { end_col = #lines[l0], hl_group = 'MessagesQuiet' })
    end
    if r.unread then
      -- bold all through, but an automated row's subject and name stay quiet: only the • stands out
      vim.api.nvim_buf_set_extmark(buf, ns, l, 0, { end_col = r.quiet and r.bullet or #lines[l0], hl_group = 'MailUnread',
        priority = 200 })
    end
    if r.direct then
      vim.api.nvim_buf_set_extmark(buf, ns, l, 0, { end_col = r.bullet, hl_group = 'MailToMe', priority = 220 })
    end
  end
  -- the bar: how many mails are listed, of how many: the mailbox's, or its unread ones in a list of the unread
  -- (the place's search or the unread filter alone); then the place, then the names of the filters that are on
  local unread_all = (search or ''):match('^%s*is:unread%s*$') and sidebar.unread and sidebar.unread(state.account, state.mailbox)
  local named = takes_filters(state) and vim.tbl_map(function(f) return f[1] end, on_filters(state.account)) or {}
  local bar = string.format(' page %d  %d', state.page, #envs)
  if aside.name[state.kind] then
    -- the Feed or Paper trail: its name and how many of it are unread
    local n = 0
    for _, e in ipairs(envs) do
      if not has_flag(e, 'seen') then n = n + 1 end
    end
    bar = ' ' .. aside.name[state.kind] .. ' · ' .. n .. ' unread'
  elseif unread_all then
    bar = bar .. ' of ' .. math.max(unread_all, #envs) .. (state.query and ' unread' or '')
  end
  if sender then
    -- whose: the name the newest mail gives, and the rest of the search when g/ added to it
    local from = envs[1] and envs[1].from and envs[1].from[1]
    local rest = vim.trim((state.query:gsub('from:%S+', '', 1)))
    bar = bar .. '  from ' .. (from and sender_name(from) or sender) .. (rest ~= '' and ('  matching ' .. rest) or '')
  elseif state.query and not unread_all then
    bar = bar .. '  matching ' .. state.query
  elseif not state.query and #named == 0 and not aside.name[state.kind] then
    bar = bar .. ' of ' .. (state.total or '?')
  end
  if #named > 0 then
    bar = bar .. ' · ' .. table.concat(named, ' · ')
  elseif not takes_filters(state) and #on_filters(state.account) > 0 then
    bar = bar .. '  (filters off in a task list)'
  end
  if sets_aside(state) then bar = bar .. aside.left(state) end
  if state.cached then bar = bar .. '  as of ' .. look.when(state.cached, os.date('%Y-%m-%d', state.cached) ~= os.date('%Y-%m-%d')) end
  bar = bar:gsub('%%', '%%%%') .. (state.kind == 'triage' and triage.bar() or '')
  local info = { key = 'mail:' .. state.account, title = function() return state.account .. ': ' .. state.mailbox end,
    busy = function() return state.loading end,
    span = function(line) if state.rows[line] and #state.envelopes > 0 then return line, line end end }
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    look.window(win, 'list', info)
    vim.wo[win].winbar = bar
  end
end

-- reload(buf[, page, on_done, quiet]): asks himalaya for the list buffer's mailbox again (its full search when
-- it has one), then calls on_done(); quiet (a background reload) shows neither the command nor "refreshing…"
function M.reload(buf, page, on_done, quiet)
  buf = buf or vim.api.nvim_get_current_buf()
  local state = lists[buf]
  if not state then return end
  if aside.name[state.kind] then return aside.reload(buf, on_done, quiet) end
  if state.kind == 'waiting' then return waiting_reload(buf, on_done, quiet) end
  state.page = page or state.page
  local search = full(state)
  local args = search and { 'envelope', 'search', '--sort', 'newest-first' } or { 'envelope', 'list' }
  vim.list_extend(args, { '-m', box(state.account, state.mailbox), '--page', tostring(state.page) })
  if search then table.insert(args, search) end
  state.loading, state.failed = not quiet, nil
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
    state.cached = nil
    -- the first page is kept for the next open (M.open shows it while himalaya is asked), and the newest mail
    -- seen for the next open's new line
    if state.page == 1 then
      cache.put('mail', state.account, list_key(state), { envelopes = state.envelopes, total = state.total })
      local newest = state.seen or 0
      for _, env in ipairs(state.envelopes) do newest = math.max(newest, stamp(env.date) or 0) end
      if newest > 0 and newest ~= state.seen then
        state.seen = newest
        cache.put('mail', state.account, 'visit:' .. list_key(state), newest)
      end
    end
    render(buf)
    state.want_group = nil
    sidebar.listed(state.account)
    if on_done then on_done() end
    finished()
  end, { quiet = quiet, relearn = true, relearned = function() M.reload(buf, page, on_done, quiet) end,
    on_fail = function(msg)
      if state.seq ~= seq then return end
      state.loading, state.want_group = false, nil
      state.failed = vim.split(tostring(msg or 'failed'), '\n', { plain = true })[1]
      if vim.api.nvim_buf_is_valid(buf) then render(buf) end
      look.redraw()
      finished()
    end })
end

-- is_role(account, mailbox, role, on_done): calls on_done(true) when the mailbox is the account's drafts or
-- trash (role): named so (the role, or Posteo's Drafts) or the one the account marks with that role (Gmail's,
-- in any language). Each account's roles are asked once per nvim.
local roles = {}
local function is_role(account, mailbox, role, on_done)
  local name = mailbox:lower()
  if name == role or name:match('/' .. role .. '$') then return on_done(true) end
  local function check() on_done(roles[account][name] == role or roles[account][box(account, mailbox):lower()] == role) end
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

-- views(names): the saved views of the accounts in names, each { name, account, mailbox, search[, kind] }, as this
-- Mac's views_file lists them (setup_machine makes it from config/machine); read each time, so gS's and a hand
-- edit show at once. A file that doesn't load is reported and gives none.
function views(names)
  if vim.fn.filereadable(views_file) == 0 then return {} end
  local ok, all = pcall(dofile, views_file)
  if not ok or type(all) ~= 'table' then
    vim.notify(vim.fn.fnamemodify(views_file, ':~') .. ': ' .. (ok and 'returns no list' or tostring(all)),
      vim.log.levels.ERROR)
    return {}
  end
  return vim.tbl_filter(function(v) return type(v) == 'table' and vim.tbl_contains(names, v[2]) end, all)
end

-- command(args): :Mail's arguments, [<account>] [<view> | <filter> | <mailbox>]: the account when the first one
-- names one, the rest the name of one of its views, or of a filter (the inbox with that filter alone on,
-- open_filter), else a mailbox (which may hold spaces, "[Gmail]/Sent Mail")
local open_filter
function M.command(args)
  M.accounts(function(names)
    local account
    if args[1] and vim.tbl_contains(names, args[1]) then account = table.remove(args, 1) end
    account = account or names[1]
    local rest = table.concat(args, ' ')
    for _, v in ipairs(views({ account })) do
      if v[1] == rest then
        if v[3] == '*' then return open_filter(account, v[1]) end
        return M.open(account, v[3], v[4], v[5])
      end
    end
    M.open(account, rest)
  end)
end

-- accounts(on_done[, silent, on_fail]): calls on_done(names) with the accounts that have a backend set up on this
-- Mac, the default first, else on_fail(); asked once per nvim. silent: none set up is no error to show (the
-- background asks). An account in the shared config without this Mac's logins has none and is left out.
-- It also finds out which of them read a store: the pimdir backend of `account list`, which is what himalaya
-- reads the account from, so there is no second list of them to keep.
local account_names
function M.accounts(on_done, silent, on_fail)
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
      if not silent then
        vim.notify('No mail account set up: ~/.config/dotfiles/himalaya.toml (docs/himalaya.md)', vim.log.levels.ERROR)
      end
      return on_fail and on_fail()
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
  end, { quiet = true, silent = silent, on_fail = on_fail })
end

-- close_reader(list): closes the windows showing the list's reader and wipes it
local function close_reader(list)
  local state = lists[list]
  local reader = state and state.reader
  if reader and vim.api.nvim_buf_is_valid(reader) then vim.api.nvim_buf_delete(reader, { force = true }) end
  if state then state.reader, state.want = nil, nil end
end

-- switch(buf, search, kind): the list buffer now lists its mailbox with this search (the place's own, nil: all
-- of it), the filters that are on, and kind ('triage', 'sender', 'feed', 'paper' or nil; any other, a view's
-- 'todo', is nil). The Feed and Paper trail come from the Senders' listing (aside.of) instead of the cache.
-- When that isn't what it listed (its full search or kind changed: also after a filter was switched), what it
-- showed goes: the rows (the ones the messages cache kept for the new search come instead, at once, until
-- himalaya answers), the reader, whose message may not be in the new list, the open groups. The new line is put
-- where this list's last visit ended. A triage or sender list and the plain mailbox share the buffer, so ip / ap
-- (a group) are bound here while the list has a kind and taken away when it has none. Returns whether it changed.
local function switch(buf, search, kind)
  local state = lists[buf]
  kind = (kind == 'triage' or kind == 'sender' or kind == 'feed' or kind == 'paper' or kind == 'waiting') and kind or nil
  local key = list_key({ account = state.account, mailbox = state.mailbox, query = search, kind = kind })
  local changed = not state.listed or state.key ~= key or state.kind ~= kind
  if kind and not state.kind then
    triage.select_keys(buf, function() return lists[buf] and lists[buf].groups end)
  elseif state.kind and not kind then
    for _, obj in ipairs({ 'ip', 'ap' }) do
      pcall(vim.keymap.del, { 'x', 'o' }, obj, { buffer = buf })
    end
  end
  state.query, state.kind, state.listed, state.key = search, kind, true, key
  if changed then
    close_reader(buf)
    local kept, at = cache.get('mail', state.account, list_key(state))
    state.envelopes, state.total = type(kept) == 'table' and kept.envelopes or {}, type(kept) == 'table' and kept.total or nil
    state.cached = #state.envelopes > 0 and at or nil
    if aside.name[kind] then state.envelopes, state.total, state.cached = aside.of(state), nil, nil end
    if kind == 'waiting' then state.envelopes, state.total, state.cached = waiting_rows(state.account) or {}, nil, nil end
    state.open, state.page = {}, 1
  end
  local seen = cache.get('mail', state.account, 'visit:' .. list_key(state))
  state.since, state.seen = tonumber(seen), tonumber(seen)
  return changed
end

-- open([account, mailbox, search, kind]): the list of an account's mailbox (the default account, the inbox, when
-- nil) in a tab of its own, or in the window of this tab that already shows a list; with search, only the
-- messages matching it (a view), else all of them; kind 'triage' (a view's fifth field) groups them by what
-- inbox_triage suggested (user/messages/triage), kind 'sender' (the sidebar's Senders entries, with a search
-- from:<address>) by the type of mail they are (user/himalaya/senders); any other kind ('todo') is as none, the
-- todo list being known by its is:flagged search. group (a triage kind: read, task, decide, none): the cursor goes to that group's first
-- row once the list has rows (the sidebar's Triage entries), once: later refreshes leave it alone. The filters
-- that are on stay on: search is the place's, they are added to it (full). focus (an envelope's id: an alert's
-- click): the cursor goes to that mail and the reader shows it, once the list has it.
function M.open(account, mailbox, search, kind, group, focus)
  if not account then
    return M.accounts(function(names) M.open(names[1], mailbox, search, kind, group, focus) end)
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
    is_role(account, mailbox, 'drafts', function(yes) if lists[buf] then lists[buf].drafts = yes end end)
    is_role(account, mailbox, 'trash', function(yes) if lists[buf] then lists[buf].trash = yes end end)
    vim.api.nvim_create_autocmd('BufWipeout', { buffer = buf, callback = function() lists[buf] = nil end })
    -- a list hidden while a sync brought something in is read again when it is shown
    vim.api.nvim_create_autocmd('BufWinEnter', { buffer = buf, callback = function()
      local st = lists[buf]
      if not st then return end
      if stores[st.account] then sync.start() end
      sync.watch()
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
  -- a triage or sender list and the plain mailbox share the buffer: the kind of the last open counts
  switch(buf, search, kind)
  -- a view's search, which leaves the Feed and Paper trail out as the plain inbox does (sets_aside)
  lists[buf].view = search
  -- the waiting list asks only when it is older than the watching nvim's 15 minutes (waiting_reload)
  lists[buf].lazy = lists[buf].kind == 'waiting' or nil
  lists[buf].want_group = lists[buf].kind == 'triage' and group or nil
  sidebar.show()
  ask_me(account)
  local function go()
    local st = lists[buf]
    for i, env in ipairs(st and st.envelopes or {}) do
      if env.id == focus then
        local line = line_of(st, i)
        for _, w in ipairs(vim.fn.win_findbuf(buf)) do pcall(vim.api.nvim_win_set_cursor, w, { line, 0 }) end
        return M.read(env, buf)
      end
    end
  end
  M.reload(buf, 1, focus and go or nil)
  sync.watch()
  require('user.messages.watch').start()
  -- the minute timer syncs at once when it starts; opening another list of a running one syncs about now
  if stores[account] then
    if ticker then sync.later(account) else sync.start() end
  end
end

-- mail_at(r, line): which of the reader r's mails (an index into r.envs) the line is in: the last one starting
-- on or above it; nil above the first (the subject)
local function mail_at(r, line)
  local index
  for i, rg in ipairs(r.ranges or {}) do
    if rg[1] <= line then index = i end
  end
  return index
end

-- context([whole]): what an action acts on: { list = list buffer, account, mailbox, ids, envelopes, reader =
-- reader buffer or nil, folded }. In a list, the message on the cursor's line or the lines of the visual
-- selection, every mail of a folded group that is on them (folded: the cursor's line alone is such a group, its
-- newest mail first); in a reader, the mail under the cursor (above the first, the one the reader was opened
-- on), or with whole (e, U, M, dd: the row's keys) every mail of its thread, newest first, as the list's row, but
-- only when the reader was opened from a folded thread row (reader.whole, set by read): opened from an unfolded
-- row (za in the list) it is that mail alone.
local function context(whole)
  local buf = vim.api.nvim_get_current_buf()
  local reader = readers[buf]
  local list = reader and reader.list or buf
  local state = lists[list]
  if not state then return nil end
  local envs, folded = {}, false
  if reader then
    local by, picked = {}, {}
    for _, env in ipairs(state.envelopes) do by[env.id] = env end
    if whole and reader.whole then
      for i = #reader.envs, 1, -1 do table.insert(picked, reader.envs[i]) end
    else
      local i = mail_at(reader, vim.fn.line('.'))
      picked = { i and reader.envs[i] or { id = reader.id } }
    end
    for _, e in ipairs(picked) do table.insert(envs, by[e.id] or (e.flags and e) or { id = e.id, flags = {} }) end
    folded = #envs > 1
  else
    local first, last = vim.fn.line('.'), vim.fn.line('.')
    if vim.fn.mode():match('^[vV\22]') then
      first, last = math.min(vim.fn.line('v'), first), math.max(vim.fn.line('v'), last)
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<Esc>', true, false, true), 'nx', false)
    end
    for l = first, last do
      local row = state.rows and state.rows[l]
      for i = row and row.from or 1, row and row.to or 0 do table.insert(envs, state.envelopes[i]) end
    end
    folded = first == last and #envs > 1
  end
  if #envs == 0 then return nil end
  return { folded = folded, list = list, account = state.account, mailbox = state.mailbox, envelopes = envs, ids = vim.tbl_map(function(e) return e.id end, envs),
    reader = reader and buf or state.reader }
end

-- the pandoc filter that flattens a mail's layout tables and drops its pictures and hidden text
local html_filter = vim.fn.fnamemodify(vim.uv.fs_realpath(vim.fn.stdpath('config')) or '', ':h') .. '/himalaya/html.lua'

-- html_text(html): an HTML body as text and whether that text is plain: Markdown through pandoc and html_filter
-- (headings, bold, links, lists and quotes kept, layout tables and pictures gone; GitHub's flavour without raw
-- HTML, a paragraph on one line, so user/messages/markdown reads it simply); without pandoc, plain text through
-- macOS's textutil (which loads nothing from the web: -noload); without either, the tags removed. Nothing is
-- fetched from the web.
local pandoc_cmd = { 'pandoc', '-f', 'html', '-t', 'gfm-raw_html', '--wrap=none', '-L', html_filter }
local function html_text(html)
  if vim.fn.executable('pandoc') == 1 then
    local res = vim.system(pandoc_cmd, { stdin = html, text = true }):wait()
    if res.code == 0 then return unseen(res.stdout), false end
  end
  if vim.fn.executable('textutil') == 1 then
    local res = vim.system({ 'textutil', '-convert', 'txt', '-stdin', '-stdout', '-format', 'html', '-noload',
      '-inputencoding', 'UTF-8' }, { stdin = html, text = true }):wait()
    if res.code == 0 then return unseen(res.stdout), true end
  end
  local text = html:gsub('<[Ss][Tt][Yy][Ll][Ee].-</[Ss][Tt][Yy][Ll][Ee]>', ''):gsub('<[Bb][Rr]%s*/?>', '\n')
      :gsub('</[Pp]>', '\n\n'):gsub('<[^>]+>', ''):gsub('&nbsp;', ' '):gsub('&lt;', '<'):gsub('&gt;', '>')
      :gsub('&amp;', '&')
  return unseen(text), true
end

-- bodies[msg] = { text, plain }: a message's body as html_text gave it (the HTML part, since a mail's plain-text
-- part is often an afterthought, else the plain text), kept while the message is, so a new layout (a resize)
-- doesn't run pandoc again
local bodies = setmetatable({}, { __mode = 'k' })
local function body_of(msg)
  if not bodies[msg] then
    local text, plain
    if msg.html then text, plain = html_text(msg.html) else text, plain = unseen(msg.text or ''), true end
    bodies[msg] = { text = text, plain = plain }
  end
  return bodies[msg].text, bodies[msg].plain
end

-- msgs[key] = a message as `message read` gave it, for the 30 read last (keep_msg), in memory only: a mail's text
-- never changes, so one read once is shown at once the next time. key: account, mailbox and id (msg_key).
-- fetching[key] = the callbacks waiting for a read that is going.
local msgs, msg_order, fetching = {}, {}, {}

local function msg_key(state, id) return state.account .. '\0' .. box(state.account, state.mailbox):lower() .. '\0' .. id end

local function keep_msg(key, msg)
  if not msgs[key] then
    table.insert(msg_order, key)
    if #msg_order > 30 then msgs[table.remove(msg_order, 1)] = nil end
  end
  msgs[key] = msg
end

-- names(list): the addresses' names (the address where there is none), for the reader's to and cc
local function names(list)
  return table.concat(vim.tbl_map(function(a) return (a.name and a.name ~= '') and a.name or a.email end, list or {}),
    ', ')
end

-- cut(text, width): text on one line, cut with … to at most width columns (fit without the padding)
local function cut(text, width)
  text = (text or ''):gsub('[\r\n\t]', ' ')
  if vim.fn.strdisplaywidth(text) <= width then return text end
  while vim.fn.strdisplaywidth(text) > width - 1 do
    text = vim.fn.strcharpart(text, 0, vim.fn.strchars(text) - 1)
  end
  return text .. '…'
end

-- layout(thread, width): the mails of a thread (or one mail) laid out for a reader width columns wide, as
-- Slack's reader lays out a thread (user/slack/chat, show). thread = { envs, msgs, open, quotes }: envs the
-- mails' envelopes oldest first, msgs[i] each one as `message read` gave it (nil while it is asked), open[id]
-- the mails shown whole, quotes[key] the quoted parts shown whole. The subject once, in bold; when older mails
-- are folded, `┆ 2 earlier · za opens them` under it; then each mail under its sender line (the initials go
-- before the name: avatar; its address and the day and time, quiet). A mail shown whole has to and cc quiet
-- under the name and the body under the name too (3 columns, the initials' width), at most 80 columns of it,
-- laid out by user/messages/markdown and user/messages/wrap (window wrap would count a hidden link's address):
-- a quote behind a quiet bar with who wrote it above, a list's marker hanging, links as their label; the part
-- that quotes an earlier mail (markdown.quoted) folded to one quiet line `┃ quoted text · za` unless
-- quotes[<id>:<n>] (its n-th such part) is set; then the attachments, which ga saves. A folded mail shows only
-- its first line of text (markdown.first_line), quiet; a mail not read yet `loading…`. A blank line goes
-- around each mail shown whole. Returns { lines, hls = { { line, from, to, group } }, links = { { line, from,
-- to, url } }, avatars = { { line, name, name_end } } (0-based lines, byte columns), ranges[i] = { first, last }
-- (1-based lines of mail i), quote_at[line] = the key of the quoted part on that line, quote_first[key] its
-- first line, earlier = the line of `┆ … earlier` or nil }. Also M.layout(msg, width), one mail without a reader.
local function layout(thread, width)
  local envs, open, quotes = thread.envs, thread.open or {}, thread.quotes or {}
  local lines, hls, links, avatars, ranges, quote_at, quote_first = {}, {}, {}, {}, {}, {}, {}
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
  local quiet = { 'MessagesQuiet' }
  local bar = { text = '┃ ', hls = { 'MessagesQuoteBar' } }
  local first = thread.msgs[1] and thread.msgs[1].headers or {}
  local subject = first.subject or envs[1].subject or ''
  put(subject ~= '' and subject or '(no subject)', 'MailSubject')
  local folded = 0
  for i = 1, #envs - 1 do
    if not open[envs[i].id] then folded = folded + 1 end
  end
  local earlier
  if folded > 0 then
    put('┆ ' .. folded .. ' earlier · za opens them', 'MessagesQuiet')
    earlier = #lines
  end

  -- lay(block): one block of a body (markdown.blocks) under the name
  local function lay(block)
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
      local head, hang = vim.list_extend({}, lead), vim.list_extend({}, lead)
      table.insert(head, { text = pad })
      table.insert(hang, { text = pad .. string.rep(' ', markdown.hang(rest)) })
      put_wrapped(wrap.lines(markdown.spans(rest, block.hls, block.plain), text_width, head, hang))
    end
  end

  local was_open = false
  for i, env in ipairs(envs) do
    local msg = thread.msgs[i]
    local whole = open[env.id] or #envs == 1
    if i > 1 and (whole or was_open) then put('') end
    was_open = whole
    local start = #lines + 1
    local h = msg and msg.headers or {}
    local from = (h.from and h.from[1]) or (env.from and env.from[1])
    local t = stamp(h.date or env.date)
    if from then
      local name = (from.name and from.name ~= '') and from.name or from.email
      local line = name .. ((name ~= from.email) and ('  <' .. from.email .. '>') or '')
      line = line .. (t and ('   ' .. look.when(t, true)) or '')
      put(line, 'MessagesQuiet', #name)
      table.insert(avatars, { #lines - 1, name, #name })
    else
      put(indent .. look.when(t, true), 'MessagesQuiet')
    end
    if not msg then
      put(indent .. 'loading…', 'MessagesQuiet')
    elseif not whole then
      local text, plain = body_of(msg)
      local line = markdown.first_line(markdown.blocks(text, plain), plain)
      put(indent .. cut(line ~= '' and line or '(no text)', math.max(text_width - #indent, 10)), 'MessagesQuiet')
    else
      for _, field in ipairs({ { 'to', h.to }, { 'cc', h.cc } }) do
        if field[2] and #field[2] > 0 then
          put_wrapped(wrap.lines({ { text = field[1] .. ' ' .. names(field[2]), hls = quiet } }, text_width,
            { { text = indent } }, { { text = indent .. '   ' } }))
        end
      end
      put('')
      local text, plain = body_of(msg)
      local blocks = markdown.blocks(text, plain)
      for _, b in ipairs(blocks) do b.plain = plain end
      local runs, k, n = markdown.quoted(blocks), 1, 0
      while k <= #blocks do
        if runs[k] then
          -- the part that quotes an earlier mail: one quiet line until za opens it
          n = n + 1
          local key = env.id .. ':' .. n
          local top = #lines + 1
          quote_first[key] = top
          if quotes[key] then
            for x = k, runs[k] do lay(blocks[x]) end
          else
            local line = indent .. '┃ quoted text · za'
            put(line, 'MessagesQuiet', #indent + #'┃')
            table.insert(hls, { #lines - 1, #indent, #indent + #'┃', 'MessagesQuoteBar' })
          end
          for l = top, #lines do quote_at[l] = key end
          k = runs[k] + 1
        else
          lay(blocks[k])
          k = k + 1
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
    end
    ranges[i] = { start, #lines }
  end
  return { lines = lines, hls = hls, links = links, avatars = avatars, ranges = ranges, quote_at = quote_at,
    quote_first = quote_first, earlier = earlier }
end
function M.layout(msg, width) return layout({ envs = { { id = 'm' } }, msgs = { msg } }, width) end

-- draw(reader[, keep, focus]): the reader's thread (readers[reader]: envs, open, quotes; each mail from got or
-- msgs) laid out for its window's width, the lines and highlights replacing what it showed, its links kept for
-- gx (M.link), its mails' lines and quoted parts for za (M.fold) and context; keep: the cursor stays where it
-- was (a resize, a mail that arrived), focus: it goes to that mail's sender line (an index into envs), else to
-- the top
local function draw(reader, keep, focus)
  local r = readers[reader]
  local win = vim.fn.win_findbuf(reader)[1]
  if not (r and win) then return end
  local state = lists[r.list]
  local thread = { envs = r.envs, msgs = {}, open = r.open, quotes = r.quotes }
  for i, env in ipairs(r.envs) do
    thread.msgs[i] = r.got[env.id] or (state and msgs[msg_key(state, env.id)])
  end
  local out = layout(thread, vim.api.nvim_win_get_width(win) - 2)
  r.links, r.ranges, r.quote_at, r.quote_first, r.earlier = out.links, out.ranges, out.quote_at, out.quote_first, out.earlier
  local kept = keep and vim.api.nvim_win_get_cursor(win)
  local cursor = focus and out.ranges[focus] and out.ranges[focus][1]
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
  for _, a in ipairs(out.avatars) do look.avatar(reader, ns, a[1], 0, a[2], a[3]) end
  vim.wo[win].wrap, vim.wo[win].linebreak, vim.wo[win].breakindent = true, true, true
  vim.wo[win].conceallevel = 0
  local line = kept and kept[1] or cursor or 1
  vim.api.nvim_win_set_cursor(win, { math.max(1, math.min(line, #out.lines)), kept and kept[2] or 0 })
  if not kept and cursor then
    -- a mail further down: its sender line near the top, the subject still on screen when it fits
    vim.api.nvim_win_call(win, function()
      vim.fn.winrestview({ topline = cursor <= vim.api.nvim_win_get_height(win) / 2 and 1 or math.max(1, cursor - 1) })
    end)
  end
  if not state then return end
  local row = 0
  for i, e in ipairs(state.envelopes) do
    if e.id == r.id then row = line_of(state, i) end
  end
  local single = #r.envs == 1
  look.window(win, 'reader', { key = 'mail:' .. state.account,
    title = function() return state.account .. ': ' .. state.mailbox end, busy = function() return state.loading end,
    span = function(l)
      if single then return 1, vim.api.nvim_buf_line_count(reader) end
      local i = mail_at(r, l)
      if i then return r.ranges[i][1], r.ranges[i][2] end
    end })
  vim.wo[win].winbar = ' ' .. (state.account .. ' · ' .. state.mailbox):gsub('%%', '%%%%') ..
      (single and '' or ('  ·  thread, ' .. #r.envs .. ' mails')) .. '%=' ..
      (row > 0 and row or '?') .. ' of ' .. #(state.rows or {}) .. ' '
end

-- fetch(state, env, on_done[, quiet]): the list's message env as himalaya reads it (without --seen: opening
-- marks nothing; a message stays unread until e, s or U says what was done with it), from msgs when it was
-- read before; one read per message at a time
local function fetch(state, env, on_done, quiet)
  local key = msg_key(state, env.id)
  if msgs[key] then return on_done(msgs[key]) end
  if fetching[key] then return table.insert(fetching[key], on_done) end
  fetching[key] = { on_done }
  run(state.account, { 'message', 'read', '-m', box(state.account, state.mailbox), env.id }, function(msg)
    keep_msg(key, msg)
    local waiting = fetching[key] or {}
    fetching[key] = nil
    for _, cb in ipairs(waiting) do cb(msg) end
  end, { quiet = quiet, on_fail = function() fetching[key] = nil end })
end

-- warm(msg): a message fetched ahead has its HTML turned into Markdown ahead too, off the main loop, so showing
-- it doesn't wait for pandoc either
local function warm(msg)
  if bodies[msg] or not msg.html or vim.fn.executable('pandoc') == 0 then return end
  vim.system(pandoc_cmd, { stdin = msg.html, text = true }, function(res)
    if res.code ~= 0 then return end
    vim.schedule(function()
      if not bodies[msg] then bodies[msg] = { text = unseen(res.stdout or ''), plain = false } end
    end)
  end)
end

-- thread_of(state, env): the mails of env's thread as the list groups them (arrange: a group of kind thread),
-- oldest first; { env } for a mail in no thread (a run's mails are each read alone)
local function thread_of(state, env)
  local group
  for _, row in ipairs(state.rows or {}) do
    for i = row.from, row.to do
      if state.envelopes[i].id == env.id then group = row.group end
    end
  end
  if not (group and group.kind == 'thread') then return { env } end
  local out = {}
  for _, row in ipairs(state.rows) do
    if row.group == group then
      for i = row.from, row.to do table.insert(out, 1, state.envelopes[i]) end
    end
  end
  return out
end

-- read([env, list]): the message on the cursor's line (or env of list) in the reader below the list, laid out
-- by layout; nothing is marked. A mail of a thread shows the whole thread (thread_of), oldest first: the older
-- mails folded, the newest and env whole, the cursor on env; the thread shows at once with the mails read
-- before (msgs) and the others fill in as they come (fetch). A mail alone shows when it has been read. In the
-- drafts, the message opens for writing instead (edit). The first mail of the list's next row is fetched
-- meanwhile (fetch, warm), so ]] and the keys that go on to it show it at once.
function M.read(env, list)
  if not list then
    local ctx = context()
    if not ctx then return end
    env, list = env or ctx.envelopes[1], ctx.list
  end
  local state = lists[list]
  if state.drafts then return M.edit(list, env) end
  -- the reader shows the message asked for last: an answer that comes after a newer ask is dropped
  state.want = env.id
  local envs = thread_of(state, env)
  -- whole: opened from a folded row of a thread, so e, U, M and dd act on all of it; from an unfolded row (za) on one mail
  local whole = #envs > 1
  for _, row in ipairs(state.rows or {}) do
    for i = row.from, row.to do
      if state.envelopes[i].id == env.id then whole = whole and row.to > row.from end
    end
  end
  local function show(msg)
    if not vim.api.nvim_buf_is_valid(list) or state.want ~= env.id then return end
    local reader = state.reader
    if not (reader and vim.api.nvim_buf_is_valid(reader)) then
      reader = vim.api.nvim_create_buf(false, true)
      state.reader = reader
      vim.bo[reader].bufhidden = 'hide'
      vim.api.nvim_create_autocmd('BufWipeout', { buffer = reader, callback = function() readers[reader] = nil end })
      require('user.himalaya.keymaps').read_keys(reader)
    end
    local focus = #envs
    for i, e in ipairs(envs) do
      if e.id == env.id then focus = i end
    end
    local r = { list = list, id = env.id, envs = envs, whole = whole, got = { [env.id] = msg },
      open = { [env.id] = true, [envs[#envs].id] = true }, quotes = {} }
    readers[reader] = r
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
    draw(reader, false, #envs > 1 and focus or nil)
    look.paint(list)
    -- the thread's other mails, each drawn in when it comes, the cursor staying
    for _, e in ipairs(envs) do
      if not r.got[e.id] and not msgs[msg_key(state, e.id)] then
        fetch(state, e, function(m)
          if readers[reader] ~= r then return end
          r.got[e.id] = m
          draw(reader, true)
        end, true)
      end
    end
    -- the next row's first mail, ahead
    for i, e in ipairs(state.envelopes) do
      local next_row = e.id == env.id and state.rows and state.rows[line_of(state, i) + 1]
      if next_row then fetch(state, state.envelopes[next_row.from], warm, true) end
    end
  end
  if #envs > 1 then return show(nil) end
  fetch(state, env, show)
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

-- to_line(list, index): the cursor of the list's windows on the line of state.envelopes[index]
local function to_line(list, index)
  local line = line_of(lists[list], index)
  for _, w in ipairs(vim.fn.win_findbuf(list)) do pcall(vim.api.nvim_win_set_cursor, w, { line, 0 }) end
  look.paint(list)
end

-- step(delta): in a reader, the next (1) or previous (-1) row of its list (a folded thread is one row, read
-- whole); from a message e took out of the list (state.stayed), the row that followed it or the one before that
function M.step(delta)
  local reader = readers[vim.api.nvim_get_current_buf()]
  local state = reader and lists[reader.list]
  if not state then return end
  local envs, line = state.envelopes, nil
  for i, env in ipairs(envs) do
    if env.id == reader.id then line = line_of(state, i) + delta end
  end
  -- the message e or s took out of the list while the reader stayed on it: on from where it was
  if not line and state.stayed and state.stayed.id == reader.id then
    local follows = #state.rows + 1
    for i, env in ipairs(envs) do
      if env.id == state.stayed.next then follows = line_of(state, i) end
    end
    line = delta > 0 and follows or follows - 1
  end
  local row = line and state.rows[line]
  if not row or #envs == 0 then return end
  for _, w in ipairs(vim.fn.win_findbuf(reader.list)) do pcall(vim.api.nvim_win_set_cursor, w, { line, 0 }) end
  look.paint(reader.list)
  return M.read(envs[row.from], reader.list)
end

-- fold_reader(buf): za in the reader: on a quoted part (folded or open) opens or folds it; on `┆ … earlier`
-- opens every older mail; on a mail, opens it or folds it to its sender line and first line. The cursor goes to
-- what it opened or folded.
local function fold_reader(buf)
  local r = readers[buf]
  local line = vim.fn.line('.')
  local key = r.quote_at and r.quote_at[line]
  if key then
    r.quotes[key] = not r.quotes[key] or nil
    draw(buf, true)
    local top = r.quote_first[key]
    if top then pcall(vim.api.nvim_win_set_cursor, 0, { top, 0 }) end
    return
  end
  if line == r.earlier then
    for i = 1, #r.envs - 1 do r.open[r.envs[i].id] = true end
    return draw(buf, true)
  end
  local i = mail_at(r, line)
  if not i or #r.envs == 1 then return end
  local id = r.envs[i].id
  r.open[id] = not r.open[id] or nil
  draw(buf, false, i)
end

-- fold(): za in a list: opens the group on the cursor's line (a thread, a run of one sender's mails) into a
-- line per mail, or folds the group the line belongs to; the cursor stays on the group's first mail. In the
-- reader: fold_reader.
function M.fold()
  local list = vim.api.nvim_get_current_buf()
  if readers[list] then return fold_reader(list) end
  local state = lists[list]
  local row = state and state.rows and state.rows[vim.fn.line('.')]
  if not (row and row.group) then return end
  local first = state.envelopes[row.from - (row.member and row.member - 1 or 0)]
  state.open[row.group.key] = not state.open[row.group.key] or nil
  render(list)
  for i, env in ipairs(state.envelopes) do
    if env == first then to_line(list, i) end
  end
end

-- fold_all(open): zR (open) and zM in a list: every group opened, or folded
function M.fold_all(open)
  local list = vim.api.nvim_get_current_buf()
  local state = lists[list]
  if not state then return end
  local here = state.rows[vim.fn.line('.')]
  local first = here and state.envelopes[here.from]
  state.open = {}
  if open then
    for _, row in ipairs(state.rows) do
      if row.group then state.open[row.group.key] = true end
    end
  end
  render(list)
  for i, env in ipairs(state.envelopes) do
    if env == first then to_line(list, i) end
  end
end

-- act(ctx, removes, args, apply[, step]): an action on ctx's messages (delete, move: removes; star, mark: apply
-- changes each envelope), done in the list first and then asked of himalaya with args, so the key doesn't wait
-- for it. When it was on the message the reader shows (in the reader, or on its line of the list), the reader
-- shows the list's next one at once, found by id, so a mailbox is gone through one decision per message; else
-- the list's cursor goes on to the row after the ones acted on (a row that left the list makes room for it).
-- Without a next one (the end of the page), a message moved or deleted closes the reader that showed it, and
-- one starred or marked stays in it. With ctx.stay (e, s), nothing moves: the reader keeps showing its message and
-- the cursor its line, and when the message left the list, state.stayed = { id, next } says which one followed
-- it, for ]] and [[ (step). When the last action in flight on the list has finished, or one failed
-- (himalaya's error is shown), the list is asked again so it is what the mailbox is. step, when the action can
-- be taken back: { text, inverse, side } (see undos); it is remembered for u and its text shown.
local inflight = {}

-- queues[account] = { items = { { args | fn, done, failed } }, running }: the commands of an account's actions,
-- one at a time in the order of the keys (`s` then `e` on a message must not race: the server, or the store's
-- queue, would see them in either order). An item is a himalaya command (args) or a function fn(done, failed)
-- that runs several (an undone move). The screen doesn't wait for them.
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
  local function done()
    q.running = false
    item.done()
    pump(account)
  end
  local function failed()
    q.running = false
    item.failed()
    pump(account)
  end
  if item.fn then return item.fn(done, failed) end
  run(account, item.args, done, { quiet = true, on_fail = failed })
end

-- settled(list): one of the list's actions has ended; after the last one the list is read again
local function settled(list)
  inflight[list] = (inflight[list] or 1) - 1
  if inflight[list] == 0 and lists[list] then sync.reload(list) end
end

-- pending: the mails Send has closed the buffer of and himalaya has not been given yet, the newest last, each
-- { state, lines, cursor, split, timer, sending, sent, send } (finish): u takes the newest back into a buffer
-- (undo_send), and the timer, send_delay milliseconds after Send, hands it to himalaya; quitting nvim hands it
-- over at once (the VimLeavePre autocmd at undo_send)
local pending, send_delay = {}, 10000
-- quitting: set by VimLeavePre; a send that fails then can't open a buffer, so its text is saved (save_unsent)
local quitting = false

-- M.save_unsent(lines): the text of a mail that could not be sent while nvim quit, in a file of its own in
-- <state>/messages/unsent/ (the directory mode 700, the file 600); returns its path, or nil and why
function M.save_unsent(lines)
  local d = vim.fn.stdpath('state') .. '/messages/unsent'
  vim.fn.mkdir(d, 'p', tonumber('700', 8))
  local path = string.format('%s/%s-%s.eml', d, os.date('%Y%m%d-%H%M%S'), vim.fn.sha256(table.concat(lines, '\n') .. vim.uv.hrtime()):sub(1, 6))
  local fd, err = vim.uv.fs_open(path, 'w', tonumber('600', 8))
  if not fd then return nil, err end
  vim.uv.fs_write(fd, table.concat(lines, '\n') .. '\n')
  vim.uv.fs_close(fd)
  return path
end

-- undos: what u takes back, the newest last, at most 10 (per nvim): each step { text, account, list, before,
-- removed, key, inverse, side }: text what was done, before the envelopes as they were, removed whether they left
-- the list, key the list's list_key then, inverse the queue items that put the mailbox back (flag_back, move_back), side() what puts back
-- what was kept beside the mailbox (triage's suggestion, the task's title and note)
local undos = {}

-- flag_back(ctx, changes): the commands that put ctx's messages' flags back after changes, { { name, on } }:
-- only for the messages a change changed, so an undone e on a selection leaves the ones read before as read
local function flag_back(ctx, changes)
  local items = {}
  for _, c in ipairs(changes) do
    local ids = {}
    for _, env in ipairs(ctx.envelopes) do
      if has_flag(env, c[1]) ~= c[2] then table.insert(ids, env.id) end
    end
    if #ids > 0 then
      table.insert(items, { args = vim.list_extend({ 'flag', c[2] and 'remove' or 'add', '-m', box(ctx.account, ctx.mailbox),
        '-f', c[1] }, ids) })
    end
  end
  return items
end

-- move_back(ctx, dest): the queue item that moves ctx's messages back from dest. A moved message has a new id
-- there, so they are found again by their Message-ID (`envelope search mid:`), then moved.
local function move_back(ctx, dest)
  local mids = {}
  for _, env in ipairs(ctx.envelopes) do
    if env.messageId then table.insert(mids, env.messageId) end
  end
  return { { fn = function(done, failed)
    if #mids == 0 then
      vim.notify('Not moved back: no Message-ID to find it by', vim.log.levels.WARN)
      return failed()
    end
    local query = {}
    for i, mid in ipairs(mids) do
      if i > 1 then table.insert(query, 'or') end
      table.insert(query, 'mid:' .. mid)
    end
    run(ctx.account, vim.list_extend({ 'envelope', 'search', '-m', box(ctx.account, dest) }, query), function(data)
      local ids = vim.tbl_map(function(e) return e.id end, data.envelopes or {})
      if #ids == 0 then
        vim.notify('Not moved back: not found in ' .. dest .. ' any more', vim.log.levels.WARN)
        return failed()
      end
      run(ctx.account, vim.list_extend({ 'message', 'move', '--from', box(ctx.account, dest), '--to',
        box(ctx.account, ctx.mailbox) }, ids), done, { quiet = true, on_fail = failed })
    end, { quiet = true, on_fail = failed })
  end } }
end

-- side(ctx): a function that puts back what is kept beside the mailbox about ctx's messages as it is now:
-- triage's suggestion and the task's title, ask and note (the agent's draft of a finished task is gone)
local function side(ctx)
  local kept = {}
  for _, env in ipairs(ctx.envelopes) do
    local key = triage.key_mail(ctx.account, env.messageId)
    kept[key] = { suggestion = vim.deepcopy(triage.get(key)), task = vim.deepcopy(tasks.get(key)) }
  end
  return function()
    for key, k in pairs(kept) do
      triage.restore(key, k.suggestion)
      tasks.restore(key, k.task)
    end
  end
end

-- remember(step, ctx, removes): step (see undos) kept for u, from ctx's messages as they are now, and its text
-- shown with "u undoes"
local function remember(step, ctx, removes)
  step.account, step.list, step.before, step.removed, step.key = ctx.account, ctx.list, vim.deepcopy(ctx.envelopes),
      removes, list_key(lists[ctx.list])
  table.insert(undos, step)
  if #undos > 10 then table.remove(undos, 1) end
  vim.notify(step.text .. '  ·  u undoes', vim.log.levels.INFO)
end

local function act(ctx, removes, args, apply, step)
  local list, state = ctx.list, lists[ctx.list]
  local acted, before = {}, vim.deepcopy(ctx.envelopes)
  local key = list_key(state)
  for _, id in ipairs(ctx.ids) do acted[id] = true end
  local shown = ctx.reader and readers[ctx.reader]
  local last
  for i, env in ipairs(state.envelopes) do
    if acted[env.id] then last = i end
  end
  local after = last and state.envelopes[last + 1]
  local reading = shown ~= nil and acted[shown.id] == true
  if removes then
    state.envelopes = vim.tbl_filter(function(e) return not acted[e.id] end, state.envelopes)
    if type(state.total) == 'number' then state.total = math.max(0, state.total - #ctx.ids) end
  else
    for _, env in ipairs(ctx.envelopes) do apply(env) end
  end
  render(list)
  local index
  for i, env in ipairs(state.envelopes) do
    if after and env.id == after.id then index = i end
  end
  if ctx.stay then
    if removes and reading then state.stayed = { id = shown.id, next = after and after.id } end
  elseif index and (reading or not removes) then
    to_line(list, index)
  end
  if ctx.stay then
    look.paint(list)
  elseif index and reading then
    M.read(state.envelopes[index], list)
  elseif removes and reading then
    close_reader(list)
  end
  inflight[list] = (inflight[list] or 0) + 1
  -- args: a himalaya command, or a function fn(done, failed) that does it another way (gmail_archive)
  table.insert(queue_of(ctx.account).items, { args = type(args) == 'table' and args or nil,
    fn = type(args) == 'function' and args or nil, done = function()
    sync.later(ctx.account)
    settled(list)
  end, failed = function()
    -- what didn't happen can't be taken back
    for i, s in ipairs(undos) do
      if s == step then table.remove(undos, i) break end
    end
    settled(list)
  end })
  pump(ctx.account)
  if not step then return end
  remember(step, { account = ctx.account, list = list, envelopes = before }, removes)
  step.key = key
end

-- undo(): u, the last e, s, U, M or dd taken back: the list shows the messages as they were at once, then
-- himalaya is asked to put them back (the flags as they were; a moved or deleted message moved back from where
-- it went), and what was kept about them beside the mailbox comes back too
function M.undo()
  -- a mail still waiting to go comes first: it is the newest thing done, and the one that can't wait
  if M.undo_send() then return end
  local step = table.remove(undos)
  if not step then return vim.notify('Nothing to undo', vim.log.levels.INFO) end
  local list, state = step.list, lists[step.list]
  -- the rows go back into the list they left, not into another search the buffer lists since (g/, a filter
  -- switched): that one is only read again
  if state and vim.api.nvim_buf_is_valid(list) and list_key(state) ~= step.key then
    inflight[list] = (inflight[list] or 0) + 1
  elseif state and vim.api.nvim_buf_is_valid(list) then
    local have = {}
    for _, env in ipairs(state.envelopes) do have[env.id] = env end
    for _, env in ipairs(step.before) do
      if have[env.id] then
        have[env.id].flags = vim.deepcopy(env.flags)
      elseif step.removed then
        table.insert(state.envelopes, vim.deepcopy(env))
        if type(state.total) == 'number' then state.total = state.total + 1 end
      end
    end
    render(list)
    for i, env in ipairs(state.envelopes) do
      if env.id == step.before[1].id then to_line(list, i) end
    end
    inflight[list] = (inflight[list] or 0) + 1
  else
    state = nil
  end
  if step.side then step.side() end
  if state then render(list) end
  local left = #step.inverse
  local function one()
    left = left - 1
    if left > 0 then return end
    sync.later(step.account)
    if state then settled(list) end
  end
  if left == 0 then
    left = 1
    one()
  end
  for _, item in ipairs(step.inverse) do
    item.done, item.failed = one, one
    table.insert(queue_of(step.account).items, item)
  end
  pump(step.account)
  vim.notify('Undone: ' .. step.text:gsub('^✓ ', ''):gsub('^★ ', ''), vim.log.levels.INFO)
end

-- count(n, one, many): "Read" for one message, "3 read" for several
local function count(n, one, many) return n == 1 and one or (n .. ' ' .. many) end

-- delete(): moves the messages to the trash (deletes them for good when they're in it already, which u can't
-- take back)
function M.delete()
  local ctx = context(true)
  if not ctx then return end
  if lists[ctx.list].kind == 'waiting' then return vim.notify(waiting.hint, vim.log.levels.INFO) end
  local gone = lists[ctx.list].trash
  if gone then vim.notify(count(#ctx.ids, 'Deleted', 'deleted') .. ' for good', vim.log.levels.INFO) end
  act(ctx, true, vim.list_extend({ 'message', 'delete', '-m', box(ctx.account, ctx.mailbox) }, ctx.ids), nil,
    not gone and { text = count(#ctx.ids, 'Deleted', 'deleted'), inverse = move_back(ctx, 'trash') } or nil)
end

-- gmail_store(account): whether the account is Gmail read from a neverest store through Gmail's API (its inbox's
-- store id is `<account>/gmail/INBOX`): such a store has the labels but no All Mail, so archive is done with the
-- API (user/himalaya/gmail.lua) instead of a move
local function gmail_store(account)
  local inbox = stores[account] and ids[account] and ids[account].inbox
  return inbox ~= nil and inbox:match('/gmail/INBOX$') ~= nil
end

-- gmail_archive(ctx): archives ctx's messages on a Gmail store, as Gmail does: the INBOX label comes off through
-- Gmail's API, and the sync after it takes them out of the store's inbox; u puts the label back the same way
local function gmail_archive(ctx)
  local mids, missing = require('user.himalaya.gmail').mids(ctx.envelopes)
  if not mids then
    return vim.notify(missing .. (missing == 1 and ' mail has' or ' mails have') ..
      ' no Message-ID, so Gmail can\'t find ' .. (missing == 1 and 'it' or 'them') .. ': nothing was archived', vim.log.levels.ERROR)
  end
  local function change(c) return function(done, failed)
    require('user.himalaya.gmail').labels(ctx.account, mids, c, done, failed)
  end end
  act(ctx, true, change({ remove = { 'INBOX' } }), nil,
    { text = count(#ctx.ids, 'Archived', 'archived'), inverse = { { fn = change({ add = { 'INBOX' } }) } } })
end

-- move([to]): moves the messages to a mailbox of their account: to, or the one picked from its mailboxes. The
-- picker starts with where the first message's sender's mail goes from now on: Feed, Paper trail or the inbox
-- (aside.choices), which moves nothing on the server; on a Gmail store, `archive` comes first (gmail_archive).
function M.move(to)
  local ctx = context(true)
  if not ctx then return end
  if lists[ctx.list].kind == 'waiting' then return vim.notify(waiting.hint, vim.log.levels.INFO) end
  local archive = gmail_store(ctx.account) and box(ctx.account, ctx.mailbox) == ids[ctx.account].inbox
  local function go(dest)
    if archive and dest == 'archive' then return gmail_archive(ctx) end
    act(ctx, true, vim.list_extend({ 'message', 'move', '--from', box(ctx.account, ctx.mailbox), '--to',
      box(ctx.account, dest) }, ctx.ids), nil,
      { text = count(#ctx.ids, 'Moved', 'moved') .. ' to ' .. dest, inverse = move_back(ctx, dest) })
  end
  if to then return go(to) end
  local extra = aside.choices(ctx) or {}
  if archive then
    table.insert(extra, 1, { text = 'archive: out of the inbox (Gmail keeps it in All Mail)', pick = function() go('archive') end })
  end
  M.pick_mailbox('move to', function(_, mailbox) go(mailbox) end, ctx.account, #extra > 0 and extra or nil)
end

-- set(ctx, names, on[, step]): adds (on) or removes the flags on ctx's messages, in the list at once and then
-- through himalaya. In a list that only shows unread mail (its full search has is:unread: the place's or the
-- unread filter's), messages marked read leave it; so do messages a filter that is on no longer matches once
-- their flags changed (s taking the star away with starred on), as far as filters.test can tell. step: its
-- text and side for u; nothing is remembered when no message's flags change.
local function set(ctx, names, on, step)
  local args = { 'flag', on and 'add' or 'remove', '-m', box(ctx.account, ctx.mailbox) }
  for _, name in ipairs(names) do vim.list_extend(args, { '-f', name }) end
  vim.list_extend(args, ctx.ids)
  if step then
    step.inverse = flag_back(ctx, vim.tbl_map(function(name) return { name, on } end, names))
    if #step.inverse == 0 then step = nil end
  end
  local state = lists[ctx.list]
  local function apply(env)
    env.flags = vim.tbl_filter(function(f) return not vim.tbl_contains(names, f.iana) end, env.flags or {})
    if on then for _, name in ipairs(names) do table.insert(env.flags, { iana = name }) end end
  end
  local leaves = on and vim.tbl_contains(names, 'seen') and (full(state) or ''):match('is:unread') ~= nil
  if not leaves and takes_filters(state) then
    local now = os.time()
    for _, env in ipairs(ctx.envelopes) do
      local after = vim.deepcopy(env)
      apply(after)
      for _, f in ipairs(on_filters(ctx.account)) do
        leaves = leaves or filters.test(f[4], after, now) == false
      end
    end
  end
  if leaves then return act(ctx, true, args, nil, step) end
  act(ctx, false, args, apply, step)
end

-- mark(read): e (read) and U (unread): marks the messages read or unread, one way only, so a selection of both
-- kinds never flips. Unread means not handled yet (docs/himalaya.md, "Going through a mailbox"). In a list of
-- the tasks (its place searched with is:flagged, as the starred view is; the starred filter doesn't make one),
-- e is a task finished, as e in Slack's Later: the star goes too and the message leaves the list. After e nothing moves (ctx.stay, see act): the reader keeps
-- showing the message and the cursor stays, ]] goes on; U goes on to the next one.
-- handled(ctx, did): e or s told triage what was done with the messages (user/messages/triage); did =
-- 'finished': the tasks are done, their kept titles go
local function handled(ctx, did)
  -- read now: their alerts drop off the badge (user/messages/alerts)
  local read = {}
  for _, env in ipairs(ctx.envelopes) do read[env.id] = true end
  require('user.messages.alerts').settle('mail:' .. ctx.account, function(it)
    if read[(it.open or {}).id] then return false end
  end)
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

-- drop_waiting(ctx): e in the waiting list: ctx's mails dropped from it for good (user/messages/waiting), nothing
-- asked of himalaya; u brings them back (defined at the end, next to the waiting list)
local drop_waiting

function M.mark(read)
  local ctx = context(true)
  if not ctx then return end
  if lists[ctx.list].kind == 'waiting' then
    if read then return drop_waiting(ctx) end
    return vim.notify(waiting.hint, vim.log.levels.INFO)
  end
  local n, back = #ctx.ids, side(ctx)
  ctx.stay = read
  if read then handled(ctx, 'read') end
  if read and (lists[ctx.list].query or ''):match('is:flagged') then
    handled(ctx, 'finished')
    local function flag(op, name)
      return vim.list_extend({ 'flag', op, '-m', box(ctx.account, ctx.mailbox), '-f', name }, vim.deepcopy(ctx.ids))
    end
    local step = { text = '✓ ' .. count(n, 'Task finished', 'tasks finished'), side = back,
      inverse = flag_back(ctx, { { 'flagged', false }, { 'seen', true } }) }
    table.insert(queue_of(ctx.account).items, { args = flag('add', 'seen'), done = function() end, failed = function() end })
    return act(ctx, true, flag('remove', 'flagged'), nil, step)
  end
  set(ctx, { 'seen' }, read, { text = read and ('✓ ' .. count(n, 'Read', 'read')) or count(n, 'Unread', 'unread'),
    side = back })
end

-- star(): s: stars the messages and marks them read, as a task is handled (it lives in the starred view, not
-- among the unread); when they're all starred already, takes the star away and leaves them read. On a folded
-- thread or run the newest mail alone gets the star, so it is one task, and all its mails are read. Nothing
-- moves after it (ctx.stay, see act), as after e.
function M.star()
  local ctx = context()
  if not ctx then return end
  if lists[ctx.list].kind == 'waiting' then return vim.notify(waiting.hint, vim.log.levels.INFO) end
  local n, back = #ctx.ids, side(ctx)
  ctx.stay = true
  local all = true
  for _, env in ipairs(ctx.envelopes) do all = all and has_flag(env, 'flagged') end
  if all then
    handled(ctx, 'finished')
    return set(ctx, { 'flagged' }, false, { text = count(n, 'Star taken away', 'stars taken away'), side = back })
  end
  handled(ctx, 'task')
  if not ctx.folded then
    return set(ctx, { 'flagged', 'seen' }, true, { text = '★ ' .. count(n, 'A task', 'tasks'), side = back })
  end
  -- a folded thread or run is one task: its newest mail gets the star, all of them are read
  local head = ctx.envelopes[1]
  local newest = { account = ctx.account, mailbox = ctx.mailbox, envelopes = { head } }
  local step = { text = '★ A task, ' .. n .. ' read', side = back,
    inverse = vim.list_extend(flag_back(newest, { { 'flagged', true } }), flag_back(ctx, { { 'seen', true } })) }
  table.insert(queue_of(ctx.account).items, { args = { 'flag', 'add', '-m', box(ctx.account, ctx.mailbox), '-f', 'flagged',
    head.id }, done = function() end, failed = function() end })
  local args = vim.list_extend({ 'flag', 'add', '-m', box(ctx.account, ctx.mailbox), '-f', 'seen' }, vim.deepcopy(ctx.ids))
  act(ctx, (full(lists[ctx.list]) or ''):match('is:unread') ~= nil, args, function(env)
    env.flags = vim.tbl_filter(function(f) return f.iana ~= 'seen' and (env ~= head or f.iana ~= 'flagged') end, env.flags or {})
    table.insert(env.flags, { iana = 'seen' })
    if env == head then table.insert(env.flags, { iana = 'flagged' }) end
  end, step)
end

-- a draft from the inbox agent shows its ✉ in the open task lists at once (user/messages/tasks)
tasks.on_draft(function()
  for buf, state in pairs(lists) do
    if vim.api.nvim_buf_is_valid(buf) and state.envelopes and (state.query or ''):match('is:flagged') then render(buf) end
  end
end)

-- in_todo(ctx[, or_waiting]): whether the action is in a task list (its place searched with is:flagged, as the todo
-- view is) or its reader (or_waiting: or in the waiting list, whose p and P draft a nudge); says where to go when not
local function in_todo(ctx, or_waiting)
  if (lists[ctx.list].query or ''):match('is:flagged') then return true end
  if or_waiting and lists[ctx.list].kind == 'waiting' then return true end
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
  if not ctx or not in_todo(ctx, true) then return end
  local nudge = lists[ctx.list].kind == 'waiting' and waiting.nudge or nil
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
        text = msg.html and (html_text(msg.html)) or msg.text or '', ask = nudge }
      one_done()
    end, { on_fail = one_done })
  end
end

-- follow_up(): P in a task list or its reader: tell the inbox agent something about this task, "About <task>: "
-- pasted into its prompt for you to finish; a task it doesn't have yet is handed over as p does
-- (user/messages/tasks)
function M.follow_up()
  local ctx = context()
  if not ctx or not in_todo(ctx, true) then return end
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
-- lists only the messages that match; an empty query lists them all again. It is the place's search: the
-- filters that are on stay on top of it (the prompt names them)
function M.search()
  local ctx = context()
  local list = ctx and ctx.list or vim.api.nvim_get_current_buf()
  local state = lists[list]
  if not state then return end
  local named = takes_filters(state) and vim.tbl_map(function(f) return f[1] end, on_filters(state.account)) or {}
  local prompt = 'Search ' .. state.mailbox .. (#named > 0 and (' (filters: ' .. table.concat(named, ', ') .. ')') or '') .. ': '
  vim.ui.input({ prompt = prompt, default = state.query or '' }, function(query)
    if query == nil then return end
    query = vim.trim(query) ~= '' and vim.trim(query) or nil
    -- a sender list stays one while its search still names a sender
    local kind = state.kind
    if kind == 'sender' and not (query or ''):match('from:%S') then kind = nil end
    switch(list, query, kind)
    state.view = nil
    M.reload(list, 1)
  end)
end

-- save_view(): gS, what the list shows saved as a view under a name it asks for, so ;@, :Mail and `inbox` open
-- it: a line added to this Mac's views_file with the list's mailbox and full search (the place's search and the
-- filters that are on).
function M.save_view()
  local ctx = context()
  local state = lists[ctx and ctx.list or vim.api.nvim_get_current_buf()]
  if not state then return end
  local search = full(state)
  if not search then
    vim.notify('No search to save: search first with g/, or switch on a filter', vim.log.levels.WARN)
    return
  end
  vim.ui.input({ prompt = 'Save ' .. state.mailbox .. ' matching ' .. search .. ' as: ' }, function(name)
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
      quote(state.mailbox), quote(search)))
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

-- browser(): go: opens the HTML of the message the cursor is on (in the reader: the one it shows) in the
-- browser, from a file in nvim's temp directory
function M.browser()
  local ctx = context()
  if not ctx then return end
  fetch(lists[ctx.list], ctx.envelopes[1], function(msg)
    if not msg.html then return vim.notify('This message has no HTML', vim.log.levels.WARN) end
    local file = vim.fn.tempname() .. '.html'
    vim.fn.writefile(vim.split(msg.html, '\n', { plain = true }), file)
    vim.ui.open(file)
  end)
end

local header_names = { 'To', 'Cc', 'Bcc', 'Subject', 'Attach' }

-- open_write(lines, state, split, cursor): a write buffer holding lines, in a window opened with split (an Ex
-- command), the cursor at cursor; state is its writes[] entry, and :w hands it to finish. Its winbar and status
-- line say which account it goes out from and what it is (state.title: "reply to Ada L."), as Slack's do.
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
  -- mail for its headers' highlighting, himalaya for the lists' status line (lualine)
  vim.bo[buf].filetype = 'mail.himalaya'
  -- the completion source (user/himalaya/complete) offers addresses on the To:, Cc: and Bcc: lines of this buffer only
  vim.b[buf].mail_write = true
  local where = state.account .. ' · ' .. (state.title or 'new message')
  look.window(vim.api.nvim_get_current_win(), 'write', { key = 'mail:' .. state.account,
    title = function() return state.account .. ': ' .. (state.title or 'new message') end, span = function() end })
  vim.wo.winbar = ' ' .. where:gsub('%%', '%%%%') .. '   %#MessagesQuiet#:w sends or saves · :q! drops it'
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
  -- a nudge (r or a in the waiting list): a reply to your own mail, to whom it went, the others in Cc
  local nudge = ctx and kind == 'reply' and lists[ctx.list].kind == 'waiting' and ctx.envelopes[1]
  if nudge then
    all = true
    local to = vim.tbl_map(function(a) return a.email end, nudge.to or {})
    if #to > 0 then vim.list_extend(args, { '--to', table.concat(to, ',') }) end
  end
  if all then table.insert(args, '--all') end
  vim.list_extend(args, { '--body', '' })
  run(account, args, function(t)
    local lines = {
      'To: ' .. addresses(t.to), 'Cc: ' .. addresses(t.cc), 'Bcc: ' .. addresses(t.bcc),
      'Subject: ' .. (t.subject or ''), 'Attach: ', '',
    }
    local body = vim.split((unseen(t.body or ''):gsub('\n+$', '')), '\n', { plain = true })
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
    local to = env and sender_name(env.from and env.from[1]) or ''
    local title = kind == 'compose' and 'new message' or kind == 'forward' and ('forward of ' .. to .. "'s") or
        nudge and ('nudge to ' .. sender_name(nudge.to and nudge.to[1])) or (all and 'reply to everyone, ' or 'reply to ') .. to
    open_write(lines, { kind = kind, title = title, account = account, mailbox = ctx and ctx.mailbox, id = ctx and ctx.ids[1],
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
      open_write(lines, { kind = 'draft', title = 'draft', account = account, mailbox = mailbox, id = env.id, list = list,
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

-- close_write(buf): the write buffer and its windows closed, whether or not it was saved
local function close_write(buf)
  if not vim.api.nvim_buf_is_valid(buf) then return end
  vim.bo[buf].modified = false
  for _, w in ipairs(vim.fn.win_findbuf(buf)) do
    if #vim.api.nvim_tabpage_list_wins(vim.api.nvim_win_get_tabpage(w)) > 1 or #vim.api.nvim_list_tabpages() > 1 then
      vim.api.nvim_win_close(w, true)
    end
  end
  if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
end

-- undo_send(): u while a mail Send closed is still waiting (the newest, send_delay after Send): it isn't sent, and
-- opens again in a buffer with its text, the cursor where it was. Returns whether there was one, so u goes on to
-- undo e, s, U, M and dd when there was none.
function M.undo_send()
  local p
  while #pending > 0 do
    p = table.remove(pending)
    if not (p.sent or p.sending) then break end
    p = nil
  end
  if not p then return false end
  if p.timer then
    p.timer:stop()
    p.timer:close()
    p.timer = nil
  end
  open_write(p.lines, p.state, p.split, p.cursor)
  vim.notify('Unsent: the message is back in its buffer', vim.log.levels.INFO)
  return true
end

-- quitting nvim while a Send waits hands it to himalaya at once (pending), and waits for the answer: the mail
-- was written to be sent, and :qa shouldn't lose it
vim.api.nvim_create_autocmd('VimLeavePre', { group = vim.api.nvim_create_augroup('user.himalaya.pending', { clear = true }),
  callback = function()
    quitting = true
    local waiting = {}
    for _, p in ipairs(vim.list_slice(pending)) do
      if not p.sent then
        -- not yet sent: handed over now; already sending (himalaya running): just waited for
        if not p.sending then
          if p.timer then
            p.timer:stop()
            p.timer:close()
            p.timer = nil
          end
          p.send()
        end
        table.insert(waiting, p)
      end
    end
    pending = {}
    if #waiting > 0 then
      local done = vim.wait(30000, function()
        for _, p in ipairs(waiting) do
          if not (p.sent or p.failed) then return false end
        end
        return true
      end, 50)
      if not done then
        for _, p in ipairs(waiting) do
          if not (p.sent or p.failed) then
            local path = M.save_unsent(p.lines)
            vim.notify('Mail may not have been sent (himalaya took over 30 s): its text is in ' ..
              (path and vim.fn.fnamemodify(path, ':~') or 'no file'), vim.log.levels.ERROR)
          end
        end
      end
    end
  end })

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
-- old draft then goes to the trash. Done, the buffer closes and the list it came from reloads. A draft is saved
-- at once; a Send waits send_delay first, the buffer already closed, so that u can take it back (undo_send).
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
  -- go(on_done, on_fail): hands the headers and the body (written to a file of its own now) to himalaya
  local function go(on_done, on_fail)
    local body_file = vim.fn.tempname()
    vim.fn.writefile(vim.list_slice(lines, body_start), body_file)
    local full = vim.list_extend(vim.deepcopy(args), { '--body-file', body_file })
    if not draft then vim.list_extend(full, choice == 1 and { '--send' } or { '--save', 'drafts' }) end
    local function done()
      vim.fn.delete(body_file)
      on_done()
    end
    local function failed(msg)
      vim.fn.delete(body_file)
      if on_fail then on_fail(msg) end
    end
    if not draft then return run(state.account, full, done, { on_fail = failed }) end
    run(state.account, full, function(raw)
      local put = choice == 1 and { 'message', 'send' } or { 'message', 'add', '-m', box(state.account, state.mailbox), '-f', 'seen', '-f', 'draft' }
      run(state.account, put, function()
        -- sent or saved anew: the old draft goes, and the buffer closes even if that fails
        run(state.account, { 'message', 'delete', '-m', box(state.account, state.mailbox), state.id }, done, { quiet = true, on_fail = done })
      end, { stdin = with_thread(raw, state.thread), on_fail = failed })
    end, { raw = true, on_fail = failed })
  end
  -- finished(): on a store a sent message or a draft is only queued until a sync delivers it, so the sync is run now
  -- and the message says which it was; then the list it came from reads again
  local function finished()
    if stores[state.account] then
      sync.now(state.account, function(ok)
        vim.notify(ok and (choice == 1 and 'Sent' or 'Saved to the drafts') or
          (choice == 1 and 'Queued, sent with the next sync' or 'Queued, saved to the drafts with the next sync'),
          ok and vim.log.levels.INFO or vim.log.levels.WARN)
      end)
    else
      vim.notify(choice == 1 and 'Sent' or 'Saved to the drafts', vim.log.levels.INFO)
    end
    if state.list and lists[state.list] then M.reload(state.list) end
  end
  if choice == 2 then
    -- a draft is saved at once, and the buffer closes with it
    return go(function()
      close_write(buf)
      finished()
    end)
  end
  -- Send: the buffer closes and the mail waits send_delay for u (undo_send); then himalaya sends it
  local lines_kept, cursor = lines, vim.api.nvim_win_get_cursor(0)
  local shown = vim.api.nvim_get_current_buf() == buf
  close_write(buf)
  local p = { state = state, lines = lines_kept, cursor = shown and cursor or { 1, 0 }, split = state.list and 'belowright split' or 'tabnew' }
  p.send = function()
    p.timer = nil
    p.sending = true
    local function over()
      p.sending, p.sent = false, true
      for i, x in ipairs(pending) do
        if x == p then table.remove(pending, i) break end
      end
    end
    go(function()
      over()
      finished()
    end, function()
      -- himalaya refused (its error is shown): the text comes back in a buffer, not lost
      over()
      p.failed = true
      if quitting then
        local path, err = M.save_unsent(p.lines)
        return vim.notify(path and ('Mail not sent: its text is in ' .. vim.fn.fnamemodify(path, ':~'))
          or ('Mail not sent, and its text could not be saved: ' .. tostring(err)), vim.log.levels.ERROR)
      end
      open_write(p.lines, p.state, p.split, p.cursor)
    end)
  end
  table.insert(pending, p)
  p.timer = vim.defer_fn(function()
    if not p.sent and not p.sending then p.send() end
  end, send_delay)
  local first = to[1] and parse_address(to[1]) or {}
  vim.notify('Sending to ' .. (sender_name(first) ~= '' and sender_name(first) or to[1]) .. (#to > 1 and (' +' .. (#to - 1)) or '') ..
    ' in ' .. (send_delay / 1000) .. ' s  ·  u unsends', vim.log.levels.INFO)
end

-- pick_mailbox([title, on_pick, account, extra]): the mailboxes of every account (or of one) in a picker, as
-- "account  mailbox", each account's inbox first; Enter opens the one picked as a list, or calls
-- on_pick(account, mailbox). extra: entries before them all, { { text, pick } }, Enter calling pick(). Opening (no on_pick), the saved views come first, as "★ account  view", then the
-- filters, as "○ account  filter", each opening the inbox with that filter alone on (open_filter). The
-- accounts are asked at the same time.
function M.pick_mailbox(title, on_pick, account, extra)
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
        for _, x in ipairs(extra or {}) do
          table.insert(picked, { pick = x.pick })
          table.insert(entries, string.format('%d\t%s', #picked, x.text))
        end
        if not on_pick then
          local fs, vs = filters.split(views(names))
          for _, v in ipairs(vs) do
            table.insert(picked, { v[2], v[3], v[4], v[5] })
            table.insert(entries, string.format('%d\t★ %s  %s', #picked, v[2], v[1]))
          end
          for _, f in ipairs(fs) do
            table.insert(picked, { f[2], filter = f[1] })
            table.insert(entries, string.format('%d\t○ %s  %s', #picked, f[2], f[1]))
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
              if p and p.pick then
                p.pick()
              elseif p and p.filter then
                open_filter(p[1], p.filter)
              elseif p then
                (on_pick or M.open)(p[1], p[2], p[3], p[4])
              end
            end,
          },
        }))
      end
      run(name, { 'mailbox', 'list' }, done, { quiet = true, on_fail = function() done({}) end })
    end
  end
  if account then show({ account }) else M.accounts(show) end
end

-- The sidebar's provider (user/messages/sidebar): this Mac's views, triage, each account's senders, then one
-- section per account with its mailboxes, each with its unread count when himalaya has told it.

-- boxes[account] = { names, unread, at, asking, counting, failed }: the account's mailboxes in order (the inbox
-- first), unread[lower-case name] the unread count of each, at when the counts were asked last
local boxes = {}
local counts_every = 60

local function box_of(account)
  if not boxes[account] then
    -- the names and counts the last nvim saw, shown until this one has asked (ask_names, ask_counts)
    local kept = cache.get('mail', account, 'boxes')
    boxes[account] = { names = type(kept) == 'table' and kept.names or nil, unread = type(kept) == 'table' and kept.unread or {} }
  end
  return boxes[account]
end

local function keep_boxes(account)
  local b = box_of(account)
  cache.put('mail', account, 'boxes', { names = b.names, unread = b.unread })
end

-- unread(account, mailbox): how many of the mailbox's messages are unread, as the last counts said; nil when
-- none were asked yet (the list's bar: render)
function sidebar.unread(account, mailbox)
  local unread = box_of(account).unread
  return unread[box(account, mailbox):lower()] or unread[mailbox:lower()]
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
    keep_boxes(account)
    sidebar.refresh()
    -- a list of the unread says how many there are in its bar
    for buf, st in pairs(lists) do
      if st.account == account and vim.api.nvim_buf_is_valid(buf) and (full(st) or ''):match('^%s*is:unread%s*$') then render(buf) end
    end
  end, { quiet = true, on_fail = function()
    b.counting = false
    sidebar.refresh()
  end })
end

-- ask_names(account): the account's mailboxes, at once, then their counts
local function ask_names(account)
  local b = box_of(account)
  if b.asking or b.asked then return end
  b.asking = true
  run(account, { 'mailbox', 'list' }, function(data)
    b.asking, b.asked, b.names = false, true, {}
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

-- whom[account] = { mails, tally, at, asking, failed, waiting }: who sent the account's newest inbox mail (the
-- sidebar's Senders and Set aside sections, the Feed and Paper trail lists): mails what senders.facts keeps of
-- each (id, sender, To, subject, date, flags), tally as senders.tally gives it, at when it was asked last,
-- waiting the callbacks of a list waiting for the answer. Kept in the messages cache ('senders': { mails = … }),
-- so a new nvim shows the last one at once; an entry of a shape before (the tally alone, or mails without their
-- ids and subjects) is dropped and asked again.
local whom = {}
local senders_every, senders_page, senders_shown = 300, 200, 12

local function whom_of(account)
  if not whom[account] then
    local kept = cache.get('mail', account, 'senders')
    local mails = type(kept) == 'table' and type(kept.mails) == 'table' and kept.mails or nil
    if mails and mails[1] and not mails[1].id then mails = nil end
    whom[account] = { mails = mails, tally = mails and senders.tally(mails) or nil, waiting = {} }
  end
  return whom[account]
end

-- write_book(buf): the addresses a write buffer's To:, Cc: and Bcc: lines complete (user/himalaya/complete), from
-- what is known without asking: the cached senders of the account's inbox, and the from, to and cc of the
-- mail in its open lists (a sent mailbox's recipients); nil for a buffer that isn't a write buffer
function M.write_book(buf)
  local state = writes[buf]
  if not state then return nil end
  local groups = {}
  local kept = whom_of(state.account).mails
  if kept then table.insert(groups, kept) end
  for _, st in pairs(lists) do
    if st.account == state.account and st.envelopes then table.insert(groups, st.envelopes) end
  end
  return require('user.himalaya.complete').book(groups, me[state.account] or nil)
end

-- alert_mail(account): what the Senders' listing says of the alerts (defined below it)
local alert_mail

-- ask_senders(account[, force, on_done, silent]): the inbox's newest senders_page envelopes, tallied by sender,
-- unless asked less than senders_every seconds ago (force: R, a Feed or Paper trail list's reload); a failure
-- leaves the last tally (silent: says nothing of it). on_done() is called when the answer (or the failure) is in,
-- at once when nothing is asked. Then the alerts (alert_mail).
local function ask_senders(account, force, on_done, silent)
  local w = whom_of(account)
  if on_done then table.insert(w.waiting, on_done) end
  local function flush()
    local waiting = w.waiting
    w.waiting = {}
    for _, cb in ipairs(waiting) do cb() end
  end
  if w.asking then return end
  if not force and os.time() - (w.at or 0) < senders_every then return flush() end
  w.asking, w.at = true, os.time()
  run(account, { 'envelope', 'list', '-m', box(account, 'inbox'), '--page-size', tostring(senders_page) }, function(data)
    w.asking, w.failed = false, nil
    w.mails = senders.facts(data.envelopes or {})
    w.tally = senders.tally(w.mails)
    cache.put('mail', account, 'senders', { mails = w.mails })
    sidebar.refresh()
    alert_mail(account)
    flush()
  end, { quiet = true, silent = silent, on_fail = function()
    w.asking, w.failed = false, true
    sidebar.refresh()
    flush()
  end })
end

-- alert_mail(account): what the inbox's newest mail says of the alerts (user/messages/alerts). Any nvim settles
-- them: an alerted mail is read once it has the seen flag. The watching nvim (user/messages/watch) also offers
-- the unread mail a person sent to your own address (the orange • of the list: to_me, not yours, not from a
-- sender that only sends), its subject as the text. Not one the focused reader shows.
alert_mail = function(account)
  local alerts = require('user.messages.alerts')
  local by = {}
  for _, m in ipairs(whom_of(account).mails or {}) do by[m.id] = m end
  alerts.settle('mail:' .. account, function(it)
    local m = by[(it.open or {}).id]
    if m and has_flag(m, 'seen') then return false end
  end)
  if not require('user.messages.watch').holding() then return end
  local items = {}
  for _, m in ipairs(whom_of(account).mails or {}) do
    local from = m.from and m.from[1]
    if not has_flag(m, 'seen') and to_me(account, m) and from and not mine(account, from) and not automated(from.email) then
      table.insert(items, { id = 'mail:' .. account .. ':' .. (m.messageId or m.id), kind = 'mail', at = stamp(m.date) or 0,
        who = sender_name(from), text = m.subject or '', open = { tool = 'mail', account = account, id = m.id, mid = m.messageId } })
    end
  end
  alerts.offer('mail:' .. account, items, function(it)
    local r = readers[vim.api.nvim_get_current_buf()]
    local st = r and lists[r.list]
    if not (st and st.account == account) then return false end
    for _, e in ipairs(r.envs or {}) do
      if e.id == it.open.id then return true end
    end
    return false
  end)
end

-- alerts_scan(done): the watching nvim's look for alerts every 5 minutes (user/messages/watch): each account's
-- inbox listing (ask_senders, at most every 5 minutes as it is), which alert_mail reads; then done(), nothing said
function M.alerts_scan(done)
  if vim.fn.executable('himalaya') == 0 then return done() end
  M.accounts(function(names)
    local left = #names
    for _, account in ipairs(names) do
      -- your address first: the alerts are the mail to it
      ask_me(account, function()
        ask_senders(account, false, function()
          left = left - 1
          if left == 0 then done() end
        end, true)
      end)
    end
  end, true, done)
end

-- open_message(o): an alert's click (user/messages/alerts, open): the account's inbox, the cursor on the mail and
-- the mail in the reader
function M.open_message(o) M.open(o.account, 'inbox', nil, nil, nil, o.id) end

-- kinds_file: this Mac's overrides of senders.kind by sender, { { address, 'feed' | 'paper' | 'inbox' } }
-- (setup_machine makes it from config/machine), read again when it changed (overrides) and added to by M's
-- first three entries (aside.choices, write_kind)
local kinds_file = vim.fn.expand('~/.config/dotfiles/mail-kinds.lua')
local kinds_read = {}

-- overrides(): kinds_file as { [address lower case] = kind }, the last line of an address winning; read again
-- when its time changed. A file that doesn't load is reported and gives none.
function overrides()
  local st = vim.uv.fs_stat(kinds_file)
  local mtime = st and (st.mtime.sec .. '.' .. st.mtime.nsec) or false
  if kinds_read.mtime == mtime then return kinds_read.map end
  local map = {}
  if st then
    -- read as data (senders.load_kinds): nothing in the file runs
    local all, why = senders.load_kinds(kinds_file)
    if all then
      for _, k in ipairs(all) do map[k[1]:lower()] = k[2] end
    else
      vim.notify(vim.fn.fnamemodify(kinds_file, ':~') .. ': ' .. tostring(why), vim.log.levels.ERROR)
    end
  end
  kinds_read = { mtime = mtime, map = map }
  return map
end

-- write_kind(email, kind): kinds_file with the lines of the address taken out and, with kind, one put in before
-- the closing brace; false (and why, shown) when the file is missing or has no closing brace of its own
local function write_kind(email, kind)
  local where = vim.fn.fnamemodify(kinds_file, ':~')
  if vim.fn.filereadable(kinds_file) == 0 then
    vim.notify('No ' .. where .. ': setup_machine makes it', vim.log.levels.ERROR)
    return false
  end
  local out, why = senders.kinds_rewrite(vim.fn.readfile(kinds_file), email, kind)
  if not out then
    vim.notify(where .. ' has ' .. why, vim.log.levels.ERROR)
    return false
  end
  vim.fn.writefile(out, kinds_file)
  return true
end

-- aside.of(state): the Feed or Paper trail list's mails (state.kind), from the Senders' listing of its account
-- (the same tables, so a flag a key changes shows in the sidebar's count too), newest first, with the filters
-- that are on where filters.keep can test them
function aside.of(state)
  local w, over, out = whom_of(state.account), overrides(), {}
  for _, m in ipairs(w.mails or {}) do
    if kind_of(state.account, m, over) == state.kind then table.insert(out, m) end
  end
  local terms = takes_filters(state) and vim.tbl_map(function(f) return f[4] end, on_filters(state.account)) or {}
  if #terms > 0 then out = filters.keep(out, terms, os.time()) or out end
  return out
end

-- aside.counts(account): { feed = n, paper = n }, the unread mails of each among the Senders' listing
function aside.counts(account)
  local c, over = { feed = 0, paper = 0 }, overrides()
  for _, m in ipairs(whom_of(account).mails or {}) do
    local kind = kind_of(account, m, over)
    if kind and not has_flag(m, 'seen') then c[kind] = c[kind] + 1 end
  end
  return c
end

-- aside.left(state): what an inbox list left out, for its bar: ` · 41 in Feed, 12 in Paper trail`, counted
-- among the Senders' listing as the list's search would find them (its unread when it lists the unread), ''
-- when it left out nothing
function aside.left(state)
  local mails = whom_of(state.account).mails or {}
  local search = full(state)
  if search then mails = filters.keep(mails, { search }, os.time()) or mails end
  local c, over = { feed = 0, paper = 0 }, overrides()
  for _, m in ipairs(mails) do
    local kind = kind_of(state.account, m, over)
    if kind then c[kind] = c[kind] + 1 end
  end
  local parts = {}
  for _, kind in ipairs({ 'feed', 'paper' }) do
    if c[kind] > 0 then table.insert(parts, c[kind] .. ' in ' .. aside.name[kind]) end
  end
  return #parts > 0 and (' · ' .. table.concat(parts, ', ')) or ''
end

-- aside.reload(buf[, on_done, quiet]): a Feed or Paper trail list asked again: the Senders' listing (forced),
-- then its mails from it
function aside.reload(buf, on_done, quiet)
  local state = lists[buf]
  state.loading = not quiet
  state.seq = (state.seq or 0) + 1
  local seq = state.seq
  render(buf)
  ask_senders(state.account, true, function()
    if state.seq ~= seq or not lists[buf] or not vim.api.nvim_buf_is_valid(buf) then return end
    state.loading, state.cached = false, nil
    state.envelopes = aside.of(state)
    render(buf)
    look.redraw()
    if on_done then on_done() end
    if state.stale then
      state.stale = nil
      M.reload(buf, nil, nil, true)
    end
  end)
end

-- aside.changed(account): the overrides changed: the account's lists drawn again (a Feed or Paper trail list
-- made again from the listing; an inbox list, which drops what is set aside now, asked again for what is back
-- in it), and the sidebar's counts
function aside.changed(account)
  for buf, st in pairs(lists) do
    if st.account == account and vim.api.nvim_buf_is_valid(buf) then
      if aside.name[st.kind] then st.envelopes = aside.of(st) end
      render(buf)
      if sets_aside(st) then sync.reload(buf) end
    end
  end
  sidebar.refresh()
end

-- aside.choices(ctx): M's first three entries for the sender of ctx's first message: `Feed: all mail from
-- <address>`, `Paper trail: …` and `Inbox: …`, the one it is now marked; each writes the address and kind to
-- kinds_file (write_kind), and u writes back what was there
function aside.choices(ctx)
  local env = ctx.envelopes[1]
  local from = env.from and env.from[1]
  local email = from and from.email and from.email:lower()
  if not email or email == '' then return nil end
  local now = kind_of(ctx.account, env, overrides()) or 'inbox'
  local out = {}
  for _, k in ipairs({ { 'feed', 'Feed' }, { 'paper', 'Paper trail' }, { 'inbox', 'Inbox' } }) do
    local text = k[2] .. ': all mail from ' .. email .. (k[1] == 'inbox' and ' (people and alerts)' or '') ..
        (now == k[1] and '  · now' or '')
    table.insert(out, { text = text, pick = function()
      local before = overrides()[email]
      if not write_kind(email, k[1]) then return end
      aside.changed(ctx.account)
      remember({ text = k[2] .. ': all mail from ' .. email, inverse = { { fn = function(done, failed)
        if not write_kind(email, before) then return failed() end
        aside.changed(ctx.account)
        done()
      end } } }, ctx, false)
    end })
  end
  return out
end

-- waits[account] = { rows, at, asks, asking }: who is waiting on you (user/messages/waiting): rows your sent mails
-- that wait and ask something (senders.facts of them, newest first), at when they were asked, asks[Message-ID] =
-- whether that mail asks something (its text read once: kept while it is among the sent mail asked for),
-- asking the callbacks while it is asked. Kept in the messages cache (key waiting), so the sidebar's count shows
-- at once after a start.
local function waits_of(account)
  if not waits[account] then
    local kept, at = cache.get('mail', account, 'waiting')
    kept = type(kept) == 'table' and kept or {}
    waits[account] = { rows = type(kept.rows) == 'table' and kept.rows or nil, at = kept.at or at,
      asks = type(kept.asks) == 'table' and kept.asks or {} }
  end
  return waits[account]
end
cache.on_clear('mail', function() for k in pairs(waits) do waits[k] = nil end end)

-- waiting_key(account, env): a waiting mail's key (triage.key_mail's), by its Message-ID, else its id
local function waiting_key(account, env) return triage.key_mail(account, env.messageId or ('id:' .. tostring(env.id))) end

-- waiting_rows(account): the waiting list's mails without the ones e dropped; nil before they were ever asked
function waiting_rows(account)
  local w = waits_of(account)
  if not w.rows then return nil end
  return vim.tbl_filter(function(env) return not waiting.dismissed(waiting_key(account, env)) end, w.rows)
end

-- ask_waiting(account, on_done[, quiet]): who is waiting on you, asked of himalaya: the sent mail of the last 14
-- days (one search), those waiting.mail keeps without the inbox, then the inbox's mail of those 14 days from the
-- people they went to (one search, the people as from: terms when there are 20 or fewer), those waiting.mail
-- still keeps with it, then the text of each not read before (message read; html_text when it has no plain text)
-- for waiting.asks. Then on_done(ok); quiet (the background): nothing said, not even a failure. One ask at a time
-- per account; a list of it on screen is drawn again.
local function ask_waiting(account, on_done, quiet)
  local w = waits_of(account)
  if w.asking then return table.insert(w.asking, on_done) end
  w.asking = { on_done }
  local function finish(ok)
    local cbs = w.asking
    w.asking = nil
    if ok then
      for buf, st in pairs(lists) do
        if st.account == account and st.kind == 'waiting' and not st.loading and vim.api.nvim_buf_is_valid(buf) then
          st.envelopes = waiting_rows(account) or {}
          render(buf)
        end
      end
      sidebar.refresh()
    end
    for _, cb in ipairs(cbs) do cb(ok) end
  end
  local opts = { quiet = true, silent = quiet, on_fail = function() finish(false) end }
  local now = os.time()
  local wopts = { me = me[account] or cache.get('mail', account, 'me') or '', now = now, stamp = stamp,
    subject_key = subject_key, automated = automated }
  run(account, { 'envelope', 'search', '-m', box(account, 'sent'), '--sort', 'newest-first', '--page-size', '100', 'date:14d' },
    function(data)
      local sent = data.envelopes or {}
      local function save(rows)
        local asks = {}
        for _, env in ipairs(sent) do
          local key = env.messageId or env.id
          if key and w.asks[key] ~= nil then asks[key] = w.asks[key] end
        end
        w.rows, w.at, w.asks = senders.facts(rows), now, asks
        cache.put('mail', account, 'waiting', { rows = w.rows, at = now, asks = asks })
        finish(true)
      end
      local first = waiting.mail(sent, {}, wopts)
      if #first == 0 then return save({}) end
      local people = waiting.recipients(first, wopts)
      local query = 'date:14d'
      if #people > 0 and #people <= 20 then
        query = query .. ' (' .. table.concat(vim.tbl_map(function(e) return 'from:' .. e end, people), ' or ') .. ')'
      end
      run(account, { 'envelope', 'search', '-m', box(account, 'inbox'), '--sort', 'newest-first', '--page-size', '200', query },
        function(found)
          local left, rows, i = waiting.mail(sent, found.envelopes or {}, wopts), {}, 0
          local function step()
            i = i + 1
            local env = left[i]
            if not env then return save(rows) end
            local key = env.messageId or env.id
            local function keep(asked)
              if asked then table.insert(rows, env) end
              step()
            end
            if waiting.dismissed(waiting_key(account, env)) then return step() end
            if w.asks[key] ~= nil then return keep(w.asks[key]) end
            run(account, { 'message', 'read', '-m', box(account, 'sent'), env.id }, function(msg)
              local text = (msg.text or '') ~= '' and msg.text or (msg.html and (html_text(msg.html))) or ''
              w.asks[key] = waiting.asks(text)
              keep(w.asks[key])
            end, { quiet = true, silent = quiet, on_fail = step })
          end
          step()
        end, opts)
    end, opts)
end

-- waiting_refresh(done): who is waiting on you in every account, asked in the background (user/messages/watch,
-- every 15 minutes), then done(); nothing without himalaya or an account
function M.waiting_refresh(done)
  if vim.fn.executable('himalaya') == 0 then return done() end
  M.accounts(function(names)
    local left = #names
    for _, account in ipairs(names) do
      ask_waiting(account, function()
        left = left - 1
        if left == 0 then done() end
      end, true)
    end
  end, true, done)
end

-- waiting_reload(buf[, on_done, quiet]): the waiting list asked again (R); quiet (a background reload, after u),
-- or opened (state.lazy) less than 15 minutes after the last ask: drawn again from what was asked last
function waiting_reload(buf, on_done, quiet)
  local state = lists[buf]
  local w = waits_of(state.account)
  local lazy = state.lazy and w.at and os.time() - w.at < 900
  state.lazy = nil
  local function show()
    if lists[buf] ~= state or not vim.api.nvim_buf_is_valid(buf) then return end
    state.loading, state.cached = false, nil
    state.envelopes = waiting_rows(state.account) or {}
    render(buf)
    look.redraw()
    if on_done then on_done() end
  end
  if quiet or lazy then return show() end
  state.loading = true
  render(buf)
  ask_waiting(state.account, show)
end

-- whom_to(account, env): the first person a mail of yours went to, and how many more it went to
local function whom_to(account, env)
  for _, a in ipairs(env.to or {}) do
    if not automated(a.email) and not mine(account, a) then return a, #env.to - 1 end
  end
  return env.to and env.to[1], math.max(0, #(env.to or {}) - 1)
end

-- render_waiting(buf): the waiting list, a row per mail of yours nobody answered, newest first
-- (user/messages/waiting's head): how long it has waited (in the mentions' colour past 3 days), ✉, to whom
-- (the first person, +n for the others) and the subject; the bar says how many and when they were asked
function render_waiting(buf)
  local state = lists[buf]
  local envs = state.envelopes
  state.groups, state.rows = nil, {}
  local now, lines, cols, old = os.time(), {}, {}, 0
  for i, env in ipairs(envs) do
    state.rows[i] = { from = i, to = i }
    local age = now - (stamp(env.date) or now)
    if waiting.old(age) then old = old + 1 end
    local to, more = whom_to(state.account, env)
    local whom = (to and sender_name(to) or '?') .. (more > 0 and (' +' .. more) or '')
    local head, c = waiting.head(waiting.age(age), '✉', whom)
    table.insert(lines, head .. (env.subject or ''):gsub('[\r\n]', ' '))
    table.insert(cols, { c = c, whom = whom, old = waiting.old(age) })
  end
  if #lines == 0 then lines = { state.loading and 'Asking mail…' or 'Nobody owes you an answer' } end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable, vim.bo[buf].modified = false, false
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for i, x in ipairs(cols) do
    vim.api.nvim_buf_set_extmark(buf, ns, i - 1, x.c.age_from, { end_col = x.c.age_to,
      hl_group = x.old and 'MessagesBadgeMention' or 'MessagesQuiet' })
    vim.api.nvim_buf_set_extmark(buf, ns, i - 1, x.c.age_to, { end_col = x.c.whom_from, hl_group = 'MessagesQuiet' })
    look.name(buf, ns, i - 1, x.c.whom_from, x.whom, x.c.whom_to)
  end
  local at = waits_of(state.account).at
  local bar = ' ' .. #envs .. (#envs == 1 and ' mail' or ' mails') .. ' waiting for an answer' ..
      (old > 0 and (' · %#MessagesBadgeMention#' .. old .. ' over 3 days%*') or '') ..
      (at and ('%=%#MessagesQuiet#asked ' .. look.when(at, os.date('%Y-%m-%d', at) ~= os.date('%Y-%m-%d')) .. ' ') or '')
  local info = { key = 'mail:' .. state.account, title = function() return state.account .. ': waiting on others' end,
    busy = function() return state.loading end,
    span = function(line) if state.rows[line] then return line, line end end }
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    look.window(win, 'list', info)
    vim.wo[win].winbar = bar
  end
end

drop_waiting = function(ctx)
  local state, w = lists[ctx.list], waits_of(ctx.account)
  local keys, gone, before = {}, {}, vim.deepcopy(ctx.envelopes)
  for _, env in ipairs(ctx.envelopes) do
    local key = waiting_key(ctx.account, env)
    table.insert(keys, key)
    gone[env.id] = true
    local to = whom_to(ctx.account, env)
    waiting.dismiss(key, (to and sender_name(to) or '?') .. ', "' .. (env.subject or '') .. '"')
  end
  state.envelopes = vim.tbl_filter(function(e) return not gone[e.id] end, state.envelopes)
  render(ctx.list)
  look.paint(ctx.list)
  sidebar.refresh()
  remember({ text = '✓ ' .. count(#keys, 'No longer waiting', 'no longer waiting'), inverse = { { fn = function(done)
    for _, key in ipairs(keys) do waiting.restore(key) end
    -- back among the rows asked last, which an ask since may have left out
    local have = {}
    w.rows = w.rows or {}
    for _, env in ipairs(w.rows) do have[env.id] = true end
    for _, env in ipairs(before) do
      if not have[env.id] then table.insert(w.rows, env) end
    end
    newest_first(w.rows)
    sidebar.refresh()
    done()
  end } } }, { account = ctx.account, list = ctx.list, envelopes = before }, true)
end

-- tally_of(account): the account's senders as the sidebar lists them, and whether they follow the filters: with
-- filters on that filters.keep can test on the kept mails, the senders with at least one mail they leave, each
-- counted over those mails (total the matching ones); else, or with a filter it can't test, the whole tally
local function tally_of(account)
  local w = whom_of(account)
  local terms = vim.tbl_map(function(f) return f[4] end, on_filters(account))
  if #terms > 0 and w.mails then
    local kept = filters.keep(w.mails, terms, os.time())
    if kept then return senders.tally(kept), true end
  end
  return w.tally, false
end

-- open_sender(account, s): the list of what the sender s (a tally entry) sent to the account's inbox, grouped by
-- type
local function open_sender(account, s) M.open(account, 'inbox', 'from:' .. s.email, 'sender') end

-- pick_sender(account): every sender of the account's tally (as the sidebar has it: tally_of) in a picker, as
-- "name  address  unread of total"; Enter opens the one picked as the sidebar's entry does
local function pick_sender(account)
  local tally = tally_of(account) or {}
  local entries = {}
  for i, s in ipairs(tally) do
    table.insert(entries, string.format('%d\t%s  %s  %s', i, s.name, s.email,
      s.unread > 0 and (s.unread .. ' unread of ' .. s.total) or tostring(s.total)))
  end
  require('fzf-lua').fzf_exec(entries, require('user.fzf-lua.config').picker(account .. ' senders', {
    fzf_opts = { ['--no-multi'] = true, ['--delimiter'] = '\t', ['--with-nth'] = '2..' },
    actions = {
      enter = function(selected)
        local s = selected[1] and tally[tonumber(selected[1]:match('^(%d+)'))]
        if s then open_sender(account, s) end
      end,
    },
  }))
end

-- refilter(account): the account's filters changed: each of its lists that now asks another search shows that
-- one's cached rows and is asked again (a hidden one when it is shown again), and the sidebar is drawn again
local function refilter(account)
  for buf, st in pairs(lists) do
    if st.account == account and st.listed and vim.api.nvim_buf_is_valid(buf) and switch(buf, st.query, st.kind) then
      if #vim.fn.win_findbuf(buf) > 0 then M.reload(buf, 1) else st.stale = true end
    end
  end
  sidebar.refresh()
end

-- flip(account, name): Enter on a filter in the sidebar: switched on or off, the lists asked again; the
-- focus stays in the sidebar (the entry's stay)
local function flip(account, name)
  on[account] = on[account] or {}
  on[account][name] = not on[account][name] or nil
  refilter(account)
end

-- open_filter(account, name): :Mail <filter>, `inbox <filter>`, ;@ on a filter: the account's inbox with that
-- filter alone on
function open_filter(account, name)
  on[account] = { [name] = true }
  M.open(account, 'inbox')
  refilter(account)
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
    for _, account in ipairs(sidebar_accounts()) do
      ask_names(account)
      ask_senders(account)
    end
  end
end

-- listed(account): a list of the account reloaded: its counts may have changed
function sidebar.listed(account)
  if not require('user.messages.sidebar').shown('mail') then return end
  sidebar.refresh()
  if box_of(account).names then ask_counts(account) end
  ask_senders(account)
end

function sidebar.title() return 'Mail' end

-- triage_keys(account, v): the triage keys of the mails the account's triage view v lists, from an open list
-- of its mailbox and search (what is on screen), else from the messages cache (the last answer); nil when
-- neither has one. The same search listed without the groups (the unread view) holds the same mails, so it
-- counts too, on screen and in the cache, where the newer of the two answers is taken: the counts are then as
-- fresh as whichever of the two lists was looked at last. Only a list without filters counts (its full search
-- is the view's), so a switch doesn't change what the groups count; a view of the inbox leaves the Feed and
-- Paper trail out of them, as its list does.
local function triage_keys(account, v)
  local mailbox = (v[3] and v[3] ~= '') and v[3] or 'inbox'
  local envs
  for _, st in pairs(lists) do
    if st.account == account and full(st) == v[4] and st.listed and not st.loading and
        box(account, st.mailbox):lower() == box(account, mailbox):lower() then
      envs = st.envelopes
    end
  end
  if not envs then
    local newest
    for _, grouped in ipairs({ true, false }) do
      local kept, at = cache.get('mail', account,
        list_key({ account = account, mailbox = mailbox, query = v[4], kind = grouped and 'triage' or nil, bare = true }))
      if type(kept) == 'table' and kept.envelopes and (not newest or (tonumber(at) or 0) > newest) then
        envs, newest = kept.envelopes, tonumber(at) or 0
      end
    end
  end
  if not envs then return nil end
  -- a triage view of the inbox leaves the Feed and Paper trail out (sets_aside), the cached answer too
  local aside_too = filters.sets_aside({ inbox = box(account, mailbox):lower() == box(account, 'inbox'):lower(),
    kind = 'triage', query = v[4], view = v[4] })
  local over = aside_too and overrides()
  local keys = {}
  for _, env in ipairs(envs) do
    if not (aside_too and kind_of(account, env, over)) then table.insert(keys, triage.key_mail(account, env.messageId)) end
  end
  return keys
end

-- more_pages(state): whether the list has more mail than it has loaded (a later page, a total above what came,
-- or a full page when himalaya gave no total): its counts are then at least what they say
local page_size = 50 -- config/himalaya/config.toml's envelope.list.page-size
local function more_pages(state)
  local n = #(state.envelopes or {})
  if state.page > 1 then return true end
  if type(state.total) == 'number' then return state.total > n end
  return n >= page_size
end

-- place_page(cur): the mails of the list on the right's place without any filter, as a state more_pages reads
-- ({ envelopes, total, page }): the list's own when no filter is on, else the place's last answer in the
-- messages cache (its first page); nil when there is none, or the list is still asking for its first
local function place_page(cur)
  if #on_filters(cur.account) == 0 then
    if #cur.envelopes == 0 and cur.loading then return nil end
    return cur
  end
  local kept = cache.get('mail', cur.account,
    list_key({ account = cur.account, mailbox = cur.mailbox, query = cur.query, kind = cur.kind, bare = true }))
  if type(kept) ~= 'table' or type(kept.envelopes) ~= 'table' then return nil end
  return { envelopes = kept.envelopes, total = kept.total, page = 1 }
end

-- filter_count(f, cur, page): the count of the filter f's entry, and whether it is a lower bound: how many
-- mails of the place on the right (cur) f leaves by itself, the same whichever filters are on, so the numbers
-- stay put while you switch (what the ones on leave together is the list's bar). Counted over the place's
-- mails without filters (page, from place_page: one page, so `12+` when there are more); nil when there is no
-- such page, the list is of another account or a task list, or filters.keep can't test f. `unread` over a
-- plain mailbox, or with no list of the account, is the mailbox's unread count instead, the truer number.
local function filter_count(f, cur, page)
  local account = f[2]
  local unread = f[4]:match('^%s*is:unread%s*$')
  if not cur or cur.account ~= account then
    if unread then return sidebar.unread(account, 'inbox') end
    return nil
  end
  if not takes_filters(cur) then return nil end
  if unread and not cur.query and not cur.kind then return sidebar.unread(account, cur.mailbox) end
  if not page then return nil end
  local kept = filters.keep(page.envelopes, { f[4] }, os.time())
  if not kept then return nil end
  return #kept, more_pages(page)
end

-- sections(): the sidebar's sections, top to bottom: Filters (the views file's lines with mailbox '*', each a
-- switch: `● unread` on, `○ starred` off, Enter flips it and the focus stays; its count from filter_count), a
-- Triage section per account (what inbox_triage left, by group, then the todo view), Views (the other views
-- but the triage and todo ones, with the unread count of those that list a mailbox's unread), a Senders section
-- per account (the first senders_shown of the tally, each with its unread count, or with filters on that can
-- be tested, of the senders with mail they leave, each with how many: tally_of; then `N more…` for the picker),
-- then each account's mailboxes. A view's kind (fifth field) 'triage' or 'todo' puts it in Triage; a todo view
-- without the field stays in Views. Senders and an account's mailboxes have orders and a search
-- (sidebar.view): Senders by most mail, most unread, newest or name, and searched over every sender of the
-- tally, all matches listed; the mailboxes in the server's order (nested), by most unread or by name (flat,
-- full names), a search listing matches flat.
function sidebar.sections()
  local _, cur = tab_list()
  local names = sidebar_accounts()
  local bars = require('user.messages.sidebar')
  local out = {}
  local function same(account, a, b) return box(account, a or ''):lower() == box(account, b or ''):lower() end
  local fs, all = filters.split(views(names))
  -- view_entry(v, text): a view's entry, marked current when its list (the place) is the one on the right
  local function view_entry(v, text)
    -- only a view of the unread has its mailbox's count: any other search finds some other number of them
    local count = (v[4] or ''):match('^%s*is:unread%s*$') and sidebar.unread(v[2], v[3] or '') or nil
    return { id = 'view\0' .. v[2] .. '\0' .. v[1], text = text,
      badge = count and count > 0 and tostring(count) or nil, unread = count ~= nil and count > 0,
      open = function() M.open(v[2], v[3], v[4], v[5]) end,
      current = cur ~= nil and cur.account == v[2] and same(v[2], cur.mailbox, v[3]) and cur.query == v[4] and
        cur.kind == (v[5] == 'triage' and 'triage' or nil) }
  end
  local switches = {}
  local page = cur and takes_filters(cur) and place_page(cur) or nil
  for _, f in ipairs(fs) do
    local is_on = (on[f[2]] or {})[f[1]] == true
    local count, more = filter_count(f, cur, page)
    table.insert(switches, { id = 'filter\0' .. f[2] .. '\0' .. f[1],
      text = (is_on and '● ' or '○ ') .. (#names > 1 and (f[2] .. '  ') or '') .. f[1],
      badge = count and count > 0 and (count .. (more and '+' or '')) or nil, unread = is_on, stay = true,
      open = function() flip(f[2], f[1]) end })
  end
  -- without a '*' line there is nothing to switch: the note says where one comes from (docs: "Saved views")
  table.insert(out, { name = 'Filters', entries = switches, note = #fs == 0 and "none: mailbox '*' in views" or nil })
  for _, account in ipairs(names) do
    local tv, dv
    for _, v in ipairs(all) do
      if v[2] == account and v[5] == 'triage' then tv = tv or v end
      if v[2] == account and v[5] == 'todo' then dv = dv or v end
    end
    local wrows = waiting_rows(account)
    if tv or dv or wrows then
      local section = { name = #names > 1 and (account .. ' triage') or 'Triage', entries = {} }
      if tv then
        section.note = triage.note()
        local keys = triage_keys(account, tv)
        if keys then
          section.entries = triage.entries(triage.counts(keys),
            function(kind) return 'triage\0' .. account .. '\0' .. kind end,
            function(kind) M.open(account, tv[3], tv[4], 'triage', kind) end)
        end
      end
      if dv then table.insert(section.entries, view_entry(dv, dv[1])) end
      -- who is waiting on you: the waiting list, how many, and how many of them over 3 days
      if wrows then
        local now = os.time()
        table.insert(section.entries, waiting.entry(vim.tbl_map(function(e) return now - (stamp(e.date) or now) end, wrows),
          'waiting\0' .. account, function() M.open(account, 'sent', nil, 'waiting') end,
          cur ~= nil and cur.account == account and cur.kind == 'waiting'))
      end
      table.insert(out, section)
    end
  end
  -- Set aside: the Feed and the Paper trail of each account, their unread among the Senders' listing
  for _, account in ipairs(names) do
    if whom_of(account).mails then
      local c = aside.counts(account)
      local section = { name = #names > 1 and (account .. ' set aside') or 'Set aside', entries = {} }
      for _, kind in ipairs({ 'feed', 'paper' }) do
        table.insert(section.entries, { id = 'aside\0' .. account .. '\0' .. kind, text = aside.name[kind],
          badge = c[kind] > 0 and tostring(c[kind]) or nil, unread = c[kind] > 0,
          open = function() M.open(account, 'inbox', nil, kind) end,
          current = cur ~= nil and cur.account == account and cur.kind == kind })
      end
      table.insert(out, section)
    end
  end
  local entries = {}
  for _, v in ipairs(all) do
    if v[5] ~= 'triage' and v[5] ~= 'todo' then
      table.insert(entries, view_entry(v, #names > 1 and (v[2] .. '  ' .. v[1]) or v[1]))
    end
  end
  if #entries > 0 then table.insert(out, { name = 'Views', entries = entries }) end
  for _, account in ipairs(names) do
    local w = whom_of(account)
    local orders = { 'most mail', 'most unread', 'newest', 'name' }
    local key = 'senders\0' .. account
    local v = bars.view('mail', key, orders)
    local section = { name = #names > 1 and (account .. ' senders') or 'Senders', entries = {}, key = key, orders = orders,
      note = not w.tally and (w.failed and 'not loaded: R tries again' or 'loading…') or nil }
    -- the tally is in the order of 'most mail'; every sender of it is searched, but only the first senders_shown
    -- are listed, unless the search narrows them. Following the filters, the badge is how many mails they leave.
    local tally, filtered = tally_of(account)
    tally = tally or {}
    if filtered and not section.note and v.search == '' then section.note = 'what the filters leave' end
    local by_order = {
      ['most unread'] = { bars.by(function(s) return s.unread end, true) },
      ['newest'] = { bars.by(function(s) return s.first or math.huge end) },
      ['name'] = { bars.by(function(s) return s.name:lower() end), bars.by(function(s) return s.email end) },
    }
    local listed = bars.sort(tally, by_order[v.order] or {})
    local searched = v.search ~= ''
    if searched then
      listed = bars.narrow(listed, v.search, function(s) return s.name .. ' ' .. s.email end)
    end
    local shown = searched and listed or vim.list_slice(listed, 1, senders_shown)
    -- two addresses of one name: each with its domain, or its part before the @ when that is the same too
    local named = {}
    for _, s in ipairs(shown) do named[s.name] = (named[s.name] or 0) + 1 end
    for _, s in ipairs(shown) do
      local text = s.name
      if named[s.name] > 1 then
        local user, domain = s.email:match('^(.-)@(.*)$')
        local alike = 0
        for _, o in ipairs(shown) do
          if o.name == s.name and o.email:match('@(.*)$') == domain then alike = alike + 1 end
        end
        text = text .. '  ' .. ((alike > 1 or not domain) and (user or s.email) or domain)
      end
      table.insert(section.entries, { id = 'sender\0' .. account .. '\0' .. s.email, text = text,
        badge = filtered and tostring(s.total) or (s.unread > 0 and tostring(s.unread) or nil), unread = s.unread > 0,
        open = function() open_sender(account, s) end,
        current = cur ~= nil and cur.account == account and sender_of(cur) == s.email and same(account, cur.mailbox, 'inbox') })
    end
    if not searched and #tally > #shown then
      table.insert(section.entries, { id = 'senders\0' .. account, text = (#tally - #shown) .. ' more…',
        open = function() pick_sender(account) end })
    end
    if section.note or searched or #section.entries > 0 then table.insert(out, section) end
  end
  for _, account in ipairs(names) do
    local b = box_of(account)
    local orders = { 'server order', 'most unread', 'name' }
    local key = 'boxes\0' .. account
    local v = bars.view('mail', key, orders)
    local section = { name = account, entries = {}, key = key, orders = orders,
      note = not b.names and (b.failed and 'not loaded: R tries again' or 'loading…') or nil }
    -- a mailbox below another (Gmail's nested labels: notifications/jira) is indented under it without the
    -- part they share; a first part that is no mailbox itself ([Gmail]/) is left out. Only in the server's
    -- order, unsearched: any other order or a search lists the mailboxes flat, by their full names.
    local nested = v.order == 'server order' and v.search == ''
    local known, depth = {}, {}
    for _, box in ipairs(b.names or {}) do known[box] = true end
    local listed = b.names or {}
    if v.order == 'most unread' then
      listed = bars.sort(listed, { bars.by(function(box) return b.unread[box:lower()] or 0 end, true) })
    elseif v.order == 'name' then
      listed = bars.sort(listed, { bars.by(function(box) return box:lower() end) })
    end
    listed = bars.narrow(listed, v.search, function(box) return box end)
    for _, box in ipairs(listed) do
      local count = b.unread[box:lower()]
      local text, parent = box, nil
      if nested then
        for cut in box:gmatch('()/') do
          if known[box:sub(1, cut - 1)] then parent = box:sub(1, cut - 1) end
        end
      end
      if parent then
        depth[box] = (depth[parent] or 0) + 1
        text = string.rep('  ', depth[box]) .. box:sub(#parent + 2)
      else
        text = box:gsub('^%[[^%]/]+%]/', '')
      end
      table.insert(section.entries, { id = 'box\0' .. account .. '\0' .. box, text = text,
        badge = count and count > 0 and tostring(count) or nil, unread = count ~= nil and count > 0,
        open = function() M.open(account, box) end,
        current = cur ~= nil and cur.account == account and same(account, cur.mailbox, box) and not cur.query and
          not cur.kind })
    end
    table.insert(out, section)
  end
  return out
end

-- reload(): R in the sidebar: the names (when not known) and the counts again, and who is waiting on you
function sidebar.reload()
  for _, account in ipairs(sidebar_accounts()) do
    local b = box_of(account)
    if b.names then ask_counts(account, true) else ask_names(account) end
    ask_senders(account, true)
    ask_waiting(account, function() end)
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

-- sync.watch(): a timer that asks again, every 5 minutes, for each list that is on screen (as Slack's lists
-- do), the cursor staying on its message; a hidden one is marked stale and read when it is shown. An account on
-- a store is left to its own minute timer (sync.start). It stops itself when no list is shown.
local watcher
function sync.watch()
  if watcher then return end
  watcher = vim.uv.new_timer()
  watcher:start(300000, 300000, vim.schedule_wrap(function()
    local any = false
    for buf, st in pairs(lists) do
      any = any or shown(buf)
      if not stores[st.account] then sync.reload(buf) end
    end
    if not any then
      watcher:stop()
      watcher:close()
      watcher = nil
    end
  end))
end

-- a reader that changed width lays its message out again for it, the cursor where it was
vim.api.nvim_create_autocmd('WinResized', { group = vim.api.nvim_create_augroup('user.himalaya.resize', { clear = true }),
  callback = function()
    for _, win in ipairs(vim.v.event.windows or {}) do
      local buf = vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win)
      if buf and readers[buf] and readers[buf].envs then draw(buf, true) end
    end
  end })

return M
