-- Slack in nvim over the slackcli CLI (docs/slack.md): a list of messages, the thread of one below it and a
-- buffer to write in, all from `slackcli … --json`, so whatever workspaces `slackcli auth` logged in to are what
-- nvim shows. A list holds one source of one workspace (its place): what's unread (all of it, or grouped by
-- triage), the unread threads, a channel, a search, the saved items (Later) or your messages nobody answered
-- (waiting, user/messages/waiting); everything done from it goes
-- through that workspace (`--workspace`). A view is a source saved under a name, in this Mac's
-- ~/.config/dotfiles/slack-views.lua; a view whose source is dms, channels or mentions is a filter instead
-- (user/slack/filters): a switch that narrows the unread and triage lists in nvim, the set that
-- is on kept per workspace while nvim runs (on, below). Used by user/slack/keymaps (the keys, which call the M.
-- functions below) and user/slack/config (:Slack). Relies on `slackcli` on PATH and the JSON its commands print
-- (each command's --help, "Notes", gives the shape); the rest is plain Lua.
--
-- A sidebar on the left of the tab (user/messages/sidebar) lists, top to bottom, the Filters (the views that are
-- filters, each a switch), a Triage section (what inbox_triage left, counted by group from the unread
-- conversations, and the todo view), the Views (the other views but triage's) and the conversations with
-- unread messages, all following the filters; its counts are the last answer of any unread list (summary),
-- asked in a call of its own (conversations unread, without --messages) only when no list has brought one.
--
-- Alerts (user/messages/alerts): each unread answer (absorb) settles what was alerted and, in the nvim that
-- watches (user/messages/watch), offers its DMs and mentions of you (alert_slack); alerts_scan looks every 5
-- minutes there, open_message is a notification's click.
--
-- Writing: :w turns the @names and #channels typed into Slack's mentions (user/slack/mentions, with the people
-- `users list` gave); the menu of people, channels and emoji is user/slack/complete (a blink.cmp source).
--
-- The messages cache (user/messages/cache) keeps between sessions the conversations ;# lists (pick), each list's
-- last answer and the names it shows, and each thread read; a list asks slackcli again (R).
-- Opening a message doesn't mark it read, because Slack keeps one read cursor per channel, so marking one would
-- mark every message before it: `e` (done) moves the cursor up to the message on purpose. After e or s the
-- reader stays on the message; ]] goes on.
local M = {}

local ns = vim.api.nvim_create_namespace('user.slack')
local look = require('user.messages.look')
local wrap = require('user.messages.wrap')
local files = require('user.messages.files')
local mrkdwn = require('user.slack.mrkdwn')
local filters = require('user.slack.filters')
local mentions = require('user.slack.mentions')
local later_mod = require('user.slack.later')

-- lists[buf] = { ws, kind, title, channel, name, query, page, latest, rows, reader, more, loading, dropped, acting }: a
-- list buffer's state. kind is one of sources (below), channel (channel is its id, name how it's shown) or
-- search (query); title the view's name it was opened as; page is the search's page, latest the channel page's
-- end (older pages: a stack of them); more the unread conversations not read; loading true while slackcli is
-- asked (reload), asked when it last was (os.time), dropped the rows ("channel/ts") actions took out since a
-- reload began, acting the ones an action took out whose slackcli call hasn't returned (a reload keeps them out
-- of its answer too), again true when a reload is wanted after the one running, stayed the row e or s took out
-- while the reader stayed on it (after), want_group the triage group the cursor goes to once the list has rows
-- (go_group). all is every row the list has (its answer, less what actions took out); rows is what it shows: all
-- narrowed by the filters that are on (narrow), the same table when none apply. Everything that goes by line
-- (the cursor, a selection, ]], the triage groups, the bar) reads rows; what the answer was (the cache, a
-- channel's older page) reads all.
-- A row is a message: { channel, cname, ts, thread_ts, user, text, replies, permalink }; an unread list's row
-- also has dm and conv_mentions, its conversation's kind and mentions of you when it was read (the summary's,
-- fresher, come first).
-- readers[buf] = { list, row, msgs, at }: a reader's state: the thread of the list's row, its messages, and at[line]
-- the message shown on each line
-- writes[buf] = { ws, channel, thread_ts, list, reader }: a write buffer's state, thread_ts nil for a new message
local lists, readers, writes = {}, {}, {}

-- names[ws][user id] = the name to show; filled from the users every slackcli answer lists, and kept in the
-- messages cache (key names) so a list read back from it shows names, not ids: names_dirty[ws] is set when an
-- answer changed one, names_loaded[ws] once the cached ones are in
local names = {}
local names_dirty, names_loaded = {}, {}
-- lookup(ws, rows, on_found): the names a list's rows still show as ids, asked of Slack (defined below whoami);
-- handle[ws]: your own handle there (whoami), left out of a group DM's people
local lookup, whoami
local handle = {}

-- row_id(row): a message's identity, "channel/ts": a reload makes new row tables, so rows are told apart by this
local function row_id(row) return row.channel .. '/' .. row.ts end

-- reasons[code]: what Slack's error codes mean, in words, for the message a failure shows (the code follows it)
local reasons = {
  is_archived = 'the conversation is archived, so it takes no new messages',
  channel_not_found = "Slack can't find the conversation, or you aren't in it",
  not_in_channel = "you aren't in that channel",
  ratelimited = 'Slack is limiting how fast it answers: try again in a minute',
  invalid_auth = 'the browser session ended: log in again (docs/slack.md, "Once per Mac")',
  not_authed = 'the browser session ended: log in again (docs/slack.md, "Once per Mac")',
  token_revoked = 'the browser session ended: log in again (docs/slack.md, "Once per Mac")',
  msg_too_long = 'the message is too long for Slack',
  message_not_found = 'Slack has no such message any more (deleted?)',
  unsupported_auth_type = "Slack's scheduling needs an app token, not the browser session (docs/slack.md, 'To look out for')",
  already_reacted = 'you have reacted with that emoji already',
  no_reaction = "you haven't reacted with that emoji",
}

-- ws_labels[profile] = the workspace's name as Slack has it (slackcli's profile is often the team id), from
-- M.workspaces; label(ws) the name to show, the profile until it is known
local ws_labels = {}
local function label(ws) return ws and (ws_labels[ws] or ws) or '' end

-- run(ws, args, on_done[, opts]): runs `slackcli <args> --json [--workspace <ws>]` without blocking nvim and calls
-- on_done(data) with its decoded output ({} when it printed nothing, which an empty result does). A failure is
-- shown, in words where Slack's code is one of reasons, with slackcli's hint, and on_done isn't called;
-- opts.on_fail is called after it. opts.stdin is given to
-- the command; opts.quiet leaves out the "Asking Slack…" message while it runs; opts.silent shows no failure either
-- (a background ask: the status line still says it); opts.plain leaves out --json, for a
-- command that has no such flag (files download), and on_done then gets {}. opts.tolerate = { [code] = true }: a
-- failure with one of these codes is not shown (only on_fail is called), for a call that may not be possible.
local function run(ws, args, on_done, opts)
  opts = opts or {}
  if vim.fn.executable('slackcli') == 0 then
    vim.notify('slackcli is not installed: brew bundle (Brewfile)', vim.log.levels.ERROR)
    if opts.on_fail then opts.on_fail() end
    return
  end
  if not opts.quiet then vim.api.nvim_echo({ { 'Asking Slack…', 'MessagesQuiet' } }, false, {}) end
  local cmd = vim.list_extend({ 'slackcli' }, args)
  if not opts.plain then table.insert(cmd, '--json') end
  if ws then vim.list_extend(cmd, { '--workspace', ws }) end
  vim.system(cmd, { text = true, stdin = opts.stdin, env = { SLACKCLI_NO_UPDATE_NOTIFIER = '1' } }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        local lines = vim.split(vim.trim(res.stderr or ''), '\n', { plain = true })
        local ok, err = pcall(vim.json.decode, lines[#lines] or '')
        local e = ok and type(err) == 'table' and type(err.error) == 'table' and err.error or nil
        local code = e and (e.slack_error or e.code)
        local msg = e and ((reasons[code] and (reasons[code] .. ' (' .. code .. ')') or e.message or code or '') ..
          (e.hint and ('; ' .. e.hint) or '')) or vim.trim(res.stderr or '')
        msg = msg ~= '' and msg or ('exit ' .. res.code)
        if not (code and opts.tolerate and opts.tolerate[code]) then
          if not opts.silent then vim.notify('Slack' .. (ws and ' (' .. label(ws) .. ')' or '') .. ': ' .. msg, vim.log.levels.ERROR) end
          look.failed('slack:' .. (ws or ''), msg)
        end
        if opts.on_fail then opts.on_fail() end
        return
      end
      local ok, data = pcall(vim.json.decode, vim.trim(res.stdout or '') ~= '' and res.stdout or '{}',
        { luanil = { object = true, array = true } })
      if not ok or type(data) ~= 'table' then data = {} end
      names[ws or ''] = names[ws or ''] or {}
      for _, u in ipairs(data.users or {}) do
        local name = (u.real_name and u.real_name ~= '') and u.real_name or u.name
        if names[ws or ''][u.id] ~= name then
          names[ws or ''][u.id], names_dirty[ws or ''] = name, true
        end
      end
      vim.api.nvim_echo({ { '' } }, false, {})
      look.failed('slack:' .. (ws or ''))
      on_done(data)
    end)
  end)
end

-- count(n, one[, many]): n with the word for one or more of it, "1 reply", "3 replies"
local function count(n, one, many) return n .. ' ' .. (n == 1 and one or many or one .. 's') end

local function who(ws, id, fallback)
  return (names[ws or ''] or {})[id] or fallback or id or ''
end

-- conv(ws, row): where a row's message is, as a list shows it: a DM by its person (lookup), a group DM by its
-- people but you (Slack names it mpdm-a--b--c-1: @a, b, c), else the name the answer gave
-- about(ws, row): a row as overrides.log names it (user/messages/triage): where and who
local about

local function conv(ws, row)
  local named = (names[ws or ''] or {})[row.channel]
  if named then return named end
  local group = (row.cname or ''):match('^#?mpdm%-(.+)%-%d+$')
  if group then
    local people = vim.tbl_filter(function(h) return h ~= handle[ws or ''] end, vim.split(group, '--', { plain = true }))
    return '@' .. table.concat(people, ', ')
  end
  return row.cname or row.channel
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

-- when(ts[, full]): a Slack timestamp (seconds.micro) in local time: the time (a list's day lines give the day);
-- full, the day too: Wed 26 Nov 09:04, with the year when it isn't this one (user/messages/look)
local function when(ts, full) return look.when(tonumber(ts), full) end

local emoji_names

-- emoji(t): Slack's :name: as the emoji (user/slack/emoji, loaded the first time); a skin tone, :+1::skin-tone-2:,
-- follows its emoji and joins it. A name it doesn't know (a workspace's own emoji, a time like 12:30:45) stays.
local function emoji(t)
  emoji_names = emoji_names or require('user.slack.emoji')
  return (t:gsub(':([%w_%+%-\']+):', function(name) return emoji_names[name] end))
end

-- attachment(a): what an attachment (a link's preview, a bot's card) shows, in Slack's mrkdwn: its pretext, its
-- title (a link to title_link), text and fields, and its blocks' text and buttons (<url|label>). Its fallback only
-- when there's none of that, and not when it's Slack's "[no preview available]".
local function attachment(a)
  local parts = {}
  local function add(s) if s and s ~= '' then table.insert(parts, s) end end
  add(a.pretext)
  if a.title and a.title ~= '' then add('*' .. (a.title_link and ('<' .. a.title_link .. '|' .. a.title .. '>') or a.title) .. '*') end
  add(a.text)
  for _, f in ipairs(a.fields or {}) do
    add(((f.title or '') ~= '' and ('*' .. f.title .. '* ') or '') .. (f.value or ''))
  end
  for _, b in ipairs(a.blocks or {}) do
    if type(b.text) == 'table' then add(b.text.text) end
    local buttons = {}
    for _, el in ipairs(b.elements or {}) do
      if el.type == 'button' and type(el.text) == 'table' then
        table.insert(buttons, el.url and ('<' .. el.url .. '|' .. el.text.text .. '>') or el.text.text)
      end
    end
    add(table.concat(buttons, '  '))
  end
  if #parts == 0 and a.fallback and not a.fallback:match('^%[?no preview available%]?$') then add(a.fallback) end
  return table.concat(parts, '\n')
end

-- readable(ws, t): Slack's text with its <…> markup resolved, for user/slack/mrkdwn: <@U…> and <#C…|name> as a
-- mention (@name, #name), <!here> as @here, <url|label> and <url> as a link, a user group by its name, the
-- entities decoded and :emoji: shown
local function readable(ws, t)
  local L, N = mrkdwn.LINK, mrkdwn.MENTION
  t = (t or ''):gsub('<@([%w]+)|?([^>]*)>', function(id, name)
    return N.open .. '@' .. (name ~= '' and name or who(ws, id)) .. N.close
  end):gsub('<#[%w]+|([^>]*)>', N.open .. '#%1' .. N.close):gsub('<#([%w]+)>', N.open .. '#%1' .. N.close)
      :gsub('<!subteam%^[%w]+|?([^>]*)>', N.open .. '%1' .. N.close)
      :gsub('<!([%w]+)|?[^>]*>', N.open .. '@%1' .. N.close)
      :gsub('<([^|>]+)|([^>]+)>', L.open .. '%2' .. L.mid .. '%1' .. L.close)
      :gsub('<([^>]+)>', function(url)
        return L.open .. url:gsub('^mailto:', '') .. L.mid .. url .. L.close
      end)
      :gsub('&lt;', '<'):gsub('&gt;', '>'):gsub('&amp;', '&')
  return emoji(t)
end

-- parts(ws, msg): what a message says, in the order the reader shows it: { { kind = 'text', text } for its
-- text, { kind = 'quote', head, text } for each attachment (a shared message, a link's preview, a bot's card;
-- head says who posted a shared message and where), { kind = 'file', text } for each file }; the text readable
-- (readable), in mrkdwn
local function parts(ws, msg)
  local out = {}
  if (msg.text or '') ~= '' then table.insert(out, { kind = 'text', text = readable(ws, msg.text) }) end
  for _, a in ipairs(msg.attachments or {}) do
    local a_text = attachment(a)
    if a_text ~= '' then
      local head = a.author_name or a.author_subname
      if head and a.channel_name then head = head .. ' in #' .. a.channel_name end
      table.insert(out, { kind = 'quote', head = head, text = readable(ws, a_text) })
    end
  end
  for _, f in ipairs(msg.files or {}) do
    table.insert(out, { kind = 'file', text = '📎 ' .. (f.name or f.title or f.id or '') })
  end
  return out
end

-- preview(ws, msg, width): the message on one line of at most width columns for a list: its text (else the first
-- attachment's) with the lines joined by · and the markup drawn; { text, marks, links } as user/messages/wrap
-- gives it. A bot's message with a card (Rootly's "New alert from …" over the alert) and a message that is only
-- a link show the card first, as the text says least there.
local function preview(ws, msg, width)
  local all = parts(ws, msg)
  local p = all[1]
  local card = all[2] and all[2].kind == 'quote' and all[2]
  if card and p.kind == 'text' then
    local only_link = vim.trim(msg.text or ''):match('^<[^>]+>$') ~= nil
    if only_link or msg.bot_id or msg.bot or msg.subtype == 'bot_message' then
      p = { text = card.text .. '\n' .. p.text }
    end
  end
  local flat = p and p.text:gsub('```', ''):gsub('\n>%s?', '\n'):gsub('^>%s?', ''):gsub('%s*\n[%s\n]*', ' · ') or ''
  local lines = wrap.lines(mrkdwn.spans(flat), math.max(width - 1, 1))
  local line = lines[1]
  if #lines > 1 then line.text = line.text .. '…' end
  return line
end

-- sender(ws, msg): who sent a message: the person's name, else the name a bot or integration gave, else "app"
-- (slackcli doesn't list bots, so a bot's id can't be looked up)
local function sender(ws, msg)
  return who(ws, msg.user or msg.bot_id, msg.username or (msg.bot_profile and msg.bot_profile.name) or
    (msg.bot_id and 'app'))
end

about = function(ws, row)
  return string.format('%s, %s: "%s"', conv(ws, row), who(ws, row.user, row.username), (row.text or ''):sub(1, 80))
end

-- unread_from(ts): the timestamp just before ts, so a read cursor set to it leaves ts itself unread
local function unread_from(ts)
  local s, us = ts:match('^(%d+)%.(%d+)$')
  if not s then return ts end
  local n = tonumber(s) * 1000000 + tonumber(us) - 1
  return string.format('%d.%06d', math.floor(n / 1000000), n % 1000000)
end

-- close_reader(list): closes the windows showing the list's reader and wipes it
local function close_reader(list)
  local state = lists[list]
  local reader = state and state.reader
  if reader and vim.api.nvim_buf_is_valid(reader) then vim.api.nvim_buf_delete(reader, { force = true }) end
  if state then
    state.reader = nil
    state.reading = (state.reading or 0) + 1 -- an answer for the reader still on its way is no longer wanted
  end
end

-- conversations[ws] = { at, entries }: the conversations you're in ({ id, name }), for ;# and ,#. Listing them
-- takes minutes, as Slack hands them out a few dozen a page (a hundred pages in a big workspace), so they're
-- kept in the messages cache (user/messages/cache, tool slack, key conversations) and listed again in the
-- background once a day old. refreshing[ws] is true while they're being listed.
local conversations, refreshing = {}, {}
local cache = require('user.messages.cache')
local triage = require('user.messages.triage')
local tasks = require('user.messages.tasks')
local waiting = require('user.messages.waiting')
-- waits: who is waiting on you, per workspace (described where it is filled, at ask_waiting)
local waits = {}

-- cached(ws): the workspace's conversations as last listed, { at, entries }, from memory or the cache; nil when
-- they never were
local function cached(ws)
  if not conversations[ws] then
    local entries, at = cache.get('slack', ws, 'conversations')
    if type(entries) == 'table' then conversations[ws] = { at = at, entries = entries } end
  end
  return conversations[ws]
end

-- channel_name(ws, id): how the conversation with this id is shown (#channel, @person), from the conversations
-- as last listed; the id itself when they don't have it
local function channel_name(ws, id)
  for _, c in ipairs((cached(ws) or {}).entries or {}) do
    if c.id == id then return c.name end
  end
  return id
end

-- sources[kind]: the lists that are neither a channel nor a search, by the name :Slack and a view give them:
-- label (in the bar), empty (shown when there's nothing) and, for the unread ones (unread = true), max (how many
-- conversations' messages are read: each costs Slack calls for the messages and every author's and channel's
-- name, which slackcli looks up again each time, 200 ms apart; the rest wait for R). slackcli reads the ones
-- mentioning you first. threads is the threads with unread replies (Slack's Threads view), saved Later's to-dos.
-- dms, channels and mentions aren't lists: they are filters (user/slack/filters) over the unread one.
local sources = {
  unread = { label = 'unread', empty = 'All caught up', unread = true, max = 15 },
  threads = { label = 'unread threads', empty = 'No unread thread replies' },
  saved = { label = 'saved for later', empty = 'Nothing saved for later' },
  -- the messages waiting to be posted (:w, Later), soonest first; each row's time is when it goes (its ts: that time
  -- and a number to tell two of one second apart), dd cancels one, and no other key has a message to act on
  scheduled = { label = 'scheduled', empty = 'Nothing scheduled', ascending = true },
  -- what's unread, grouped by what inbox_triage suggested (user/messages/triage), a conversation's rows together
  triage = { label = 'unread, sorted', empty = 'All caught up', unread = true, max = 15, triage = true },
  -- your messages that ask something nobody answered (user/messages/waiting; ask_waiting, below), drawn by
  -- render_waiting; e drops one from it for good, r nudges
  waiting = { label = 'waiting on others', empty = 'Nobody owes you an answer' },
}

-- A list is a place (its kind and key: the unread or triage list, a channel, a search, saved, threads) and the
-- filters that are on, which narrow what it shows in nvim (narrow, below) without asking Slack anything else:
-- what the list asks, its cache key, its sidebar entry and what a key does go by the place alone.
-- on[ws] = { [source] = true }: the workspace's filters that are on (dms, channels, mentions), shared by the
-- tabs, kept while nvim runs; a source no view of the views file is a filter for any more is ignored
local on = {}
-- views(found): the views file's lines (defined below, with the file)
local views

-- filter_views(ws): the workspace's views that are filters, { name, ws, source }, in the file's order
local function filter_views(ws) return (filters.split(views({ ws }))) end

-- on_of(ws): the filters that are on in the workspace, { [source] = true }, only those a view still makes
local function on_of(ws)
  local set, out = on[ws] or {}, {}
  for _, f in ipairs(filter_views(ws)) do
    if set[f.source] then out[f.source] = true end
  end
  return out
end

-- on_names(ws): the names of the filters that are on, in the file's order, for the list's bar
local function on_names(ws)
  local set, out = on[ws] or {}, {}
  for _, f in ipairs(filter_views(ws)) do
    if set[f.source] and not vim.tbl_contains(out, f.name) then table.insert(out, f.name) end
  end
  return out
end

-- narrow(buf): the list's rows from all and the filters that are on (defined with the sidebar's switches);
-- filtered_more(state): how many unread conversations the filters leave that the list didn't read (below the
-- summary, which it counts)
local narrow, filtered_more

-- whole(state): true for a list whose answer is the unread conversations (it fills the summary by itself)
local function whole(state)
  local src = sources[state.kind]
  return src and src.unread
end

-- stale(state): whether an unread list's answer isn't the one the filters on now want. state.types is what
-- its answer was asked with (filters.types: a kind alone, nil for every kind). An answer of every kind serves a
-- kind filter too, unless it left conversations unread (state.more): then that kind's may be among them, and
-- asking for the kind alone reads its first 15. An answer of one kind serves only that kind's filter.
local function stale(state)
  if not whole(state) then return false end
  local want = filters.types(on_of(state.ws))
  if state.types == want then return false end
  return state.types ~= nil or (state.more or 0) > 0
end

-- list_title(state): what the list's status line calls it: the workspace and the view, source, channel or search
local function list_title(state)
  local src = sources[state.kind]
  return label(state.ws) .. ': ' .. (state.title or src and src.label or state.kind == 'search' and
    'matching ' .. (state.query or '') or state.name)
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

-- render(buf): writes a list buffer's rows, one line each: a gutter of 4 columns with  (a paperclip, as in
-- mail's list) at column 2 when the message has files (Slack's messages carry no saved flag, so no *), the time
-- (ending at column 9 as in mail's list), the channel (not in a channel's own list, quiet), the sender (short, 16 columns),
-- the message on one line with its markup drawn (preview) and, when it has replies, "↳ n" at the end. In a list
-- whose days mostly have one message (look.dated) the day goes in the row in place of the gutter (left out where
-- the row above has it), else a line above each day's first row (user/messages/look). Each sender has their
-- initials, except in a channel's own list, where the coloured name is enough; a bot's row is quiet all through.
-- A message's reactions aren't in the list, only in the reader.
local render_waiting
local function render(buf)
  local state = lists[buf]
  if state.kind == 'waiting' then return render_waiting(buf) end
  local src = sources[state.kind]
  local lines, cols = {}, {}
  local wide = state.kind ~= 'channel'
  -- a triage list: each conversation's rows together (the newest conversation first), then grouped by suggestion
  local function key(row) return triage.key_slack(state.ws, row.channel) end
  state.groups = nil
  if src and src.triage then
    local newest = {}
    for _, row in ipairs(state.rows) do
      newest[row.channel] = math.max(newest[row.channel] or 0, tonumber(row.ts) or 0)
    end
    table.sort(state.rows, function(a, b)
      if a.channel ~= b.channel then return newest[a.channel] > newest[b.channel] end
      return (tonumber(a.ts) or 0) > (tonumber(b.ts) or 0)
    end)
    state.groups = triage.order(state.rows, key)
  end
  local stamps = {}
  for i, row in ipairs(state.rows) do stamps[i] = tonumber(row.ts) or 0 end
  local dated = state.groups ~= nil or look.dated(stamps)
  local win = vim.fn.win_findbuf(buf)[1]
  -- the sign column takes 2, the initials 3
  local width = (win and vim.api.nvim_win_get_width(win) or vim.o.columns) - 2 - (wide and 3 or 0)
  -- the channel column: 16 columns, 24 in a window of about 155 or more; a name too long for it loses the words it
  -- shares with another channel in the list (#alert-swe-operations-backend next to #alert-swe-ride-…:
  -- #…operations-backend), the part that tells them apart, before the end is cut
  local cwidth = width >= 150 and 24 or 16
  local channels = {}
  if wide then for _, row in ipairs(state.rows) do channels[conv(state.ws, row)] = true end end
  local function cut_channel(name)
    if vim.fn.strdisplaywidth(name) <= cwidth or not name:match('^[#@]') then return name end
    local mine = vim.split(name:sub(2), '-', { plain = true })
    local shared = 0
    for other in pairs(channels) do
      if other ~= name and other:sub(1, 1) == name:sub(1, 1) then
        local theirs = vim.split(other:sub(2), '-', { plain = true })
        local n = 0
        while n < #mine - 1 and mine[n + 1] == theirs[n + 1] do n = n + 1 end
        shared = math.max(shared, n)
      end
    end
    if shared == 0 then return name end
    return name:sub(1, 1) .. '…' .. table.concat(mine, '-', shared + 1)
  end
  local last_day, last_channel
  for _, row in ipairs(state.rows) do
    -- a triage list's reason, at the end of each conversation's first row (the text makes room for it)
    local sug = state.groups and row.channel ~= last_channel and triage.get(key(row))
    last_channel = row.channel
    local why = sug and ('  · ' .. (sug.kind == 'task' and sug.title ~= '' and sug.title or sug.why or '')) or ''
    -- in Later, what's kept about the task: its title, your note, the agent's draft
    local label = state.kind == 'saved' and tasks.label(tasks.key_saved(state.ws, row.channel, row.ts)) or ''
    if label ~= '' then why = '  · ' .. label end
    local t = tonumber(row.ts)
    local day = t and os.date('%Y-%m-%d', t)
    local date = (dated and t and day ~= last_day) and look.day(t) or ''
    last_day = day
    local has_files = type(row.files) == 'table' and #row.files > 0
    local head, c0 = look.head(when(row.ts), dated and date or nil, not dated and (has_files and '  ' or '   ') or nil)
    local c1 = #head
    if wide then head = head .. fit(cut_channel(conv(state.ws, row)), cwidth) .. '  ' end
    local c2 = #head
    local name = who(state.ws, row.user, row.username)
    head = head .. fit(look.short(name), 16)
    local c3 = #head
    head = head .. '  '
    local replies = (row.replies or 0) > 0 and ('  ↳ ' .. row.replies) or ''
    local room = math.max(20, width - wrap.width(head) - (replies ~= '' and 8 or 0) - wrap.width(why))
    local p = preview(state.ws, row, room)
    local body = p.text
    if replies ~= '' then body = body .. string.rep(' ', room - wrap.width(body)) .. replies end
    table.insert(cols, { c1, c2, c3, name, #head, p.marks, replies ~= '' and #head + #p.text, c0, has_files,
      why ~= '' and #head + #body or nil })
    table.insert(lines, head .. body .. why)
  end
  -- the filters that are on and narrow this list, by name; a list they don't narrow says they are off here
  local takes = filters.takes(state.kind)
  local named = on_names(state.ws)
  if #lines == 0 and state.loading then
    lines = { 'Asking Slack…' }
  elseif #lines == 0 and takes and #named > 0 and #state.all > 0 then
    lines = { 'Nothing here with ' .. table.concat(named, ' · ') .. ' on: Enter on one in the sidebar switches it off' }
  elseif #lines == 0 then
    lines = { src and src.empty or state.kind == 'search' and 'Nothing matches ' .. (state.query or '') or 'No messages' }
  end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable, vim.bo[buf].modified = false, false
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  -- a channel's unread part: a line above the newest message read, when a newer one is above it (before the
  -- day lines, so it is drawn above the day's)
  local new = 0
  if state.kind == 'channel' and state.last_read and #state.latest == 0 then
    local lr = tonumber(state.last_read) or 0
    for i, row in ipairs(state.rows) do
      if (tonumber(row.ts) or 0) <= lr then
        if i > 1 then
          new = i - 1
          vim.api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { virt_lines_above = true, strict = false,
            virt_lines = { { { '  ▲ new ' .. string.rep('─', math.max(10, width - 20)) .. ' read ▼', 'SlackNew' } } } })
        end
        break
      end
    end
  end
  if not dated then look.days(buf, ns, stamps) end
  if state.groups then triage.mark(buf, ns, state.groups) end
  go_group(buf)
  for i, c in ipairs(cols) do
    local l = i - 1
    vim.api.nvim_buf_set_extmark(buf, ns, l, c[8], { end_col = c[1] - 2, hl_group = 'SlackDate' })
    if c[9] then vim.api.nvim_buf_set_extmark(buf, ns, l, 2, { end_col = 2 + #'', hl_group = 'MessagesQuiet', priority = 200 }) end
    if wide then vim.api.nvim_buf_set_extmark(buf, ns, l, c[1], { end_col = c[2] - 2, hl_group = 'SlackListChannel' }) end
    local bot = state.rows[i].bot
    -- an app slackcli can't name gets a gear, not the initials of "app"
    local mark = state.rows[i].unnamed and c[4] == 'app' and '' or nil
    if wide then look.avatar(buf, ns, l, c[2], c[4], c[3], bot, mark) else look.name(buf, ns, l, c[2], c[4], c[3], bot) end
    for _, m in ipairs(c[6]) do
      vim.api.nvim_buf_set_extmark(buf, ns, l, c[5] + m[1], { end_col = c[5] + m[2], hl_group = m[3], strict = false })
    end
    if bot then vim.api.nvim_buf_set_extmark(buf, ns, l, c[3], { end_col = #lines[i], hl_group = 'MessagesQuiet', priority = 200 }) end
    if c[7] then vim.api.nvim_buf_set_extmark(buf, ns, l, c[7], { end_col = #lines[i], hl_group = 'MessagesQuiet' }) end
    if c[10] then vim.api.nvim_buf_set_extmark(buf, ns, l, c[10], { end_col = #lines[i], hl_group = 'MessagesQuiet', priority = 210 }) end
  end
  -- an unread list reads the first conversations (src.max): the bar says how many of how many, and that the
  -- others come with R once e has taken some away
  local read = {}
  for _, row in ipairs(state.rows) do read[row.channel] = true end
  local shown = vim.tbl_count(read)
  local more = state.more or 0
  -- narrowed by filters, the conversations not read are those of the summary the filters leave
  if takes and #named > 0 then more = filtered_more(state) end
  -- then the names of the filters that are on, after the place, as mail's bar has them; a list they don't
  -- narrow (a conversation, Later, a search, the threads) says so, so a switch left on isn't taken for one that
  -- hides messages or tasks
  local names = ''
  if takes and #named > 0 then
    names = ' · ' .. table.concat(named, ' · ')
  elseif #named > 0 then
    names = '  (filters off here)'
  end
  local bar = string.format(' %s%s%s%s', state.kind == 'channel' and (state.name or '') .. '  ' ..
    (new > 0 and ('%#SlackNew#' .. new .. ' new%*  ') or '') or '',
    more > 0 and (shown .. ' of ' .. count(shown + more, 'conversation') .. ' · ') or '',
    count(#state.rows, 'message') .. names:gsub('%%', '%%%%'),
    state.page and ('  page ' .. state.page .. ' of ' .. (state.pages or '?')) or '') ..
    (state.groups and triage.bar() or '') ..
    (more > 0 and ('%=%#MessagesQuiet#' .. more .. ' more: e some, then R ') or '')
  local info = { key = 'slack:' .. state.ws, title = function() return list_title(state) end,
    busy = function() return state.loading end,
    span = function(line) if state.rows[line] then return line, line end end }
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    look.window(win, 'list', info)
    vim.wo[win].winbar = bar
  end
end

-- render_waiting(buf): the waiting list (sources.waiting), a row per message of yours nobody answered, newest
-- first (user/messages/waiting's head): how long it has waited (in the mentions' colour past 3 days), @ for a DM
-- or a group DM, # for a thread, to whom (the person, the people, the channel) and what you wrote; the bar says
-- how many and when they were asked
render_waiting = function(buf)
  local state = lists[buf]
  local win = vim.fn.win_findbuf(buf)[1]
  local width = (win and vim.api.nvim_win_get_width(win) or vim.o.columns) - 2
  local now, lines, cols, old = os.time(), {}, {}, 0
  for _, row in ipairs(state.rows) do
    local age = now - (tonumber(row.ts) or now)
    if waiting.old(age) then old = old + 1 end
    local whom = conv(state.ws, row)
    if row.dm and not whom:find(',') then whom = look.short((whom:gsub('^@', ''))) end
    local head, c = waiting.head(waiting.age(age), row.thread_ts and '#' or '@', whom)
    local p = preview(state.ws, row, math.max(20, width - wrap.width(head)))
    table.insert(lines, head .. p.text)
    table.insert(cols, { c = c, whom = whom, marks = p.marks, old = waiting.old(age), at = #head })
  end
  if #lines == 0 then lines = { state.loading and 'Asking Slack…' or sources.waiting.empty } end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable, vim.bo[buf].modified = false, false
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for i, x in ipairs(cols) do
    local l = i - 1
    vim.api.nvim_buf_set_extmark(buf, ns, l, x.c.age_from, { end_col = x.c.age_to,
      hl_group = x.old and 'MessagesBadgeMention' or 'MessagesQuiet' })
    vim.api.nvim_buf_set_extmark(buf, ns, l, x.c.age_to, { end_col = x.c.whom_from, hl_group = 'MessagesQuiet' })
    look.name(buf, ns, l, x.c.whom_from, x.whom, x.c.whom_to)
    for _, m in ipairs(x.marks) do
      vim.api.nvim_buf_set_extmark(buf, ns, l, x.at + m[1], { end_col = x.at + m[2], hl_group = m[3], strict = false })
    end
  end
  local at = waits[state.ws] and waits[state.ws].at
  local bar = ' ' .. count(#state.rows, 'message') .. ' waiting for an answer' ..
      (old > 0 and (' · %#MessagesBadgeMention#' .. old .. ' over 3 days%*') or '') ..
      (at and ('%=%#MessagesQuiet#asked ' .. look.when(at, os.date('%Y-%m-%d', at) ~= os.date('%Y-%m-%d')) .. ' ') or '')
  local info = { key = 'slack:' .. state.ws, title = function() return list_title(state) end,
    busy = function() return state.loading end,
    span = function(line) if state.rows[line] then return line, line end end }
  for _, w in ipairs(vim.fn.win_findbuf(buf)) do
    look.window(w, 'list', info)
    vim.wo[w].winbar = bar
  end
end

-- row_of(ws, msg, channel, cname): a message of slackcli's answer as a list row
local function row_of(msg, channel, cname)
  return { channel = channel, cname = cname, ts = msg.ts, thread_ts = msg.thread_ts, user = msg.user or msg.bot_id,
    bot = (msg.bot_id ~= nil or msg.subtype == 'bot_message') or nil,
    username = msg.username or (msg.bot_profile and msg.bot_profile.name) or (msg.bot_id and 'app'), text = msg.text,
    unnamed = msg.bot_id and not (msg.username or msg.bot_profile and msg.bot_profile.name) or nil,
    subtype = msg.subtype, bot_id = msg.bot_id, files = msg.files,
    attachments = msg.attachments, replies = msg.reply_count, latest_reply = msg.latest_reply, permalink = msg.permalink }
end

-- conversation_name(ws, c): how a conversation is shown: #channel, @person for a DM, @ and the names for a group
-- DM, so @ in a picker finds every DM
local function conversation_name(ws, c)
  if c.is_im then return '@' .. who(ws, c.user, c.name) end
  if c.is_mpim or (c.name or ''):match('^mpdm%-') then
    return '@' .. (c.name or ''):gsub('^mpdm%-', ''):gsub('%-%d+$', ''):gsub('%-%-', ', ')
  end
  return '#' .. (c.name or c.id or '')
end

-- results[key] = { rows, more }: each list's last answer (its first page), by result_key, kept while nvim runs
-- and in the messages cache (key list:<kind>:<key>, with the names), so a list opened again, after a restart
-- too, shows it at once while slackcli is asked again, which takes up to a minute
local results = {}

-- pending[key] = the reloads waiting for the prefetch's ask of the list with this result_key, as { ok, fail }, so
-- the list being opened takes that answer instead of asking Slack a second time
local pending = {}

-- :Messages clear-cache: what is held in memory goes too, or it would be written straight back
cache.on_clear('slack', function()
  for _, t in ipairs({ results, conversations, names, names_dirty, names_loaded }) do
    for k in pairs(t) do t[k] = nil end
  end
end)

-- load_names(ws): the cached names of the workspace's users, under any this nvim has learnt, once
local function load_names(ws)
  if names_loaded[ws] then return end
  names_loaded[ws] = true
  local saved = cache.get('slack', ws, 'names')
  if type(saved) ~= 'table' then return end
  names[ws] = names[ws] or {}
  for id, name in pairs(saved) do names[ws][id] = names[ws][id] or name end
end

-- save_names(ws): the names to the cache when an answer changed any
local function save_names(ws)
  if not names_dirty[ws] then return end
  names_dirty[ws] = nil
  cache.put('slack', ws, 'names', names[ws])
end

-- summary[ws] = { at, saved, convs, threads, failed }: what's unread in the workspace as the last unread answer
-- listed it, for the sidebar: convs[id] = { id, name, dm, mentions, count, more, unread, last_read }. last_read
-- is the conversation's read cursor, when an answer with the messages gave it (a channel's new line). count is the number
-- of unread messages the answer carries (an app token's unread_count, else the messages read: `more` says there
-- are more), nil when the conversation was only listed. threads is the answer's { has_unreads, mention_count }.
-- It is kept in the messages cache too (key summary), so the sidebar shows the last counts at once after a
-- start (saved = when they were asked) while slackcli asks again (10 s for the counts, a minute for an unread
-- list); at is set only by an answer of this nvim, so nothing takes cached counts for fresh ones.
local summary = {}

cache.on_clear('slack', function() for k in pairs(summary) do summary[k] = nil end end)

-- restore(ws): the workspace's summary, from the cache when this nvim has none yet; nil when neither has one
local function restore(ws)
  if summary[ws] then return summary[ws] end
  local saved, at = cache.get('slack', ws, 'summary')
  if type(saved) ~= 'table' or type(saved.convs) ~= 'table' then return nil end
  summary[ws] = { convs = saved.convs, threads = saved.threads, saved = saved.at or at }
  return summary[ws]
end

-- save_summary(ws): the summary to the cache, after an answer or a conversation marked read
local function save_summary(ws)
  local s = summary[ws]
  if s and (s.at or s.saved) then
    cache.put('slack', ws, 'summary', { convs = s.convs, threads = s.threads, at = s.at or s.saved })
  end
end

-- sidebar: the sidebar's provider (user/messages/sidebar), made below, once views and open_source exist
local sidebar = {}

-- is_dm(c): whether a conversation of slackcli's answer is a DM or a group DM (the filters' dms), not a channel
local function is_dm(c)
  return (c.is_im or c.is_mpim or (c.name or ''):match('^mpdm%-')) and true or false
end

-- alert_slack(ws, data): the alerts of an unread answer (user/messages/alerts; defined with the reader's text,
-- below)
local alert_slack

-- absorb(ws, data, partial): takes an unread answer into summary. An answer of every type replaces it; one of
-- some types (partial) can't tell what the others' state is: true only adds and updates, a kind ('dms' or
-- 'channels', an answer of every unread conversation of that kind) replaces that kind's and leaves the other's. Then
-- its alerts.
local function absorb(ws, data, partial)
  local s = restore(ws) or { convs = {} }
  summary[ws] = s
  local before = s.convs
  if not partial then
    s.convs = {}
  elseif partial ~= true then
    s.convs = {}
    for id, c in pairs(before) do
      if c.dm ~= (partial == 'dms') then s.convs[id] = c end
    end
  end
  for _, c in ipairs(data.unread_channels or {}) do
    local mentions = c.mention_count or 0
    local n = c.unread_count or (c.messages and #c.messages) or nil
    -- an answer without the messages (the counts' own call) keeps a count an earlier one brought: a
    -- conversation marked read since left the summary (forget), so what is kept is still unread
    local old = before[c.id]
    local more = c.has_more
    if n == nil and old and old.count then n, more = old.count, old.more end
    local last_read = c.last_read or (old and old.last_read)
    if c.has_unreads ~= false or mentions > 0 or (n or 0) > 0 then
      s.convs[c.id] = { id = c.id, name = conversation_name(ws, c), dm = is_dm(c), mentions = mentions, count = n,
        more = more, unread = true, last_read = last_read }
    end
  end
  if data.threads then s.threads = data.threads end
  if not partial then s.at = os.time() end
  s.failed = nil
  save_summary(ws)
  sidebar.refresh()
  alert_slack(ws, data)
end

-- forget(ws, channel): a conversation marked read leaves the summary, so the sidebar needn't ask again; returns
-- what puts it back (e failed)
local function forget(ws, channel)
  local s = summary[ws]
  local conv = s and s.convs[channel]
  if not conv then return function() end end
  s.convs[channel] = nil
  save_summary(ws)
  sidebar.refresh()
  -- its alerts are read now: the badge drops them
  require('user.messages.alerts').settle('slack:' .. ws, function(it)
    if (it.open or {}).channel == channel and not (it.open or {}).thread_ts then return false end
  end)
  return function()
    local now = summary[ws]
    if now and not now.convs[channel] then now.convs[channel] = conv end
    save_summary(ws)
    sidebar.refresh()
  end
end

-- conv_facts(ws, row): what the filters read of a row's conversation, { dm, mentions }: the summary's (the
-- newest unread answer), else what the row kept from the answer it came in, else its name (@ for a DM)
local function conv_facts(ws, row)
  local s = restore(ws)
  local c = s and s.convs[row.channel]
  if c then return c end
  local dm = row.dm
  if dm == nil then dm = (row.cname or ''):match('^@') ~= nil or row.channel:match('^D') ~= nil end
  return { dm = dm, mentions = row.conv_mentions or 0 }
end

filtered_more = function(state)
  local s, had, n = restore(state.ws), {}, 0
  for _, row in ipairs(state.all) do had[row.channel] = true end
  local set = on_of(state.ws)
  for _, c in pairs(s and s.convs or {}) do
    if not had[c.id] and filters.passes(c, set) then n = n + 1 end
  end
  return n
end

local function result_key(state)
  if (state.page or 1) > 1 or #state.latest > 0 then return nil end
  return state.ws .. '\0' .. state.kind .. '\0' .. tostring(state.key)
end

-- remember(state, rows, more): the list's answer kept, in memory and in the cache; not for a page but the first
local function remember(state, rows, more)
  local key = result_key(state)
  if not key or state.kind == 'waiting' then return end
  results[key] = { rows = rows, more = more }
  cache.put('slack', state.ws, 'list:' .. state.kind .. ':' .. tostring(state.key), results[key])
  save_names(state.ws)
end

-- last_answer(state): the list's last answer, { rows, more }, from memory or the cache (after a restart); nil
-- when there is none
local waiting_rows
local function last_answer(state)
  if state.kind == 'waiting' then
    local rows = waiting_rows(state.ws)
    return rows and { rows = rows } or nil
  end
  local key = result_key(state)
  if not key then return nil end
  if not results[key] then
    local saved = cache.get('slack', state.ws, 'list:' .. state.kind .. ':' .. tostring(state.key))
    if type(saved) == 'table' and type(saved.rows) == 'table' then
      load_names(state.ws)
      results[key] = saved
    end
  end
  return results[key]
end

-- waits[ws] = { rows, at, answered, asking }: who is waiting on you in the workspace (user/messages/waiting): rows
-- the waiting list's rows (your messages that ask and nobody answered, newest first; each has waiting, its key,
-- and dm), at when they were asked, answered[key] = ts the messages found answered (an answer stays, so each is
-- read once; kept 8 days), asking the callbacks waiting while it is asked. Kept in the messages cache (key
-- waiting) without asking, so the sidebar's count shows at once after a start.
cache.on_clear('slack', function() for k in pairs(waits) do waits[k] = nil end end)

local function waits_of(ws)
  if not waits[ws] then
    local kept, at = cache.get('slack', ws, 'waiting')
    kept = type(kept) == 'table' and kept or {}
    waits[ws] = { rows = type(kept.rows) == 'table' and kept.rows or nil, at = kept.at or at,
      answered = type(kept.answered) == 'table' and kept.answered or {} }
  end
  return waits[ws]
end

-- waiting_rows(ws): the waiting list's rows without the ones e dropped; nil before they were ever asked
waiting_rows = function(ws)
  local w = waits_of(ws)
  if not w.rows then return nil end
  return vim.tbl_filter(function(r) return not waiting.dismissed(r.waiting) end, w.rows)
end

-- waiting_row(ws, c, uid): a candidate of waiting.slack as a list row
local function waiting_row(ws, c, uid)
  local m, ch = c.match, c.match.channel or {}
  local row = row_of(m, ch.id, ch.is_im and '@' .. who(ws, ch.user, ch.name) or '#' .. (ch.name or ch.id or ''))
  row.thread_ts, row.user, row.dm, row.waiting = c.thread_ts, uid, c.dm, tasks.key_saved(ws, ch.id, m.ts)
  return row
end

-- ask_waiting(ws, on_done[, quiet]): who is waiting on you, asked of Slack: your messages of the last 8 days
-- (`search messages from:<@you> after:…`, up to 3 pages of 100), those waiting.slack keeps, then each one's DM
-- or thread read (one call each, but for those found answered before or dropped with e) to see whether
-- someone answered. Then on_done(ok); quiet (the background): nothing said, not even a failure. One ask at a
-- time per workspace: a call meanwhile waits for it. A list of it on screen is drawn again.
local function ask_waiting(ws, on_done, quiet)
  local w = waits_of(ws)
  if w.asking then return table.insert(w.asking, on_done) end
  w.asking = { on_done }
  local function finish(ok)
    local cbs = w.asking
    w.asking = nil
    if ok then
      for buf, st in pairs(lists) do
        if st.ws == ws and st.kind == 'waiting' and not st.loading and vim.api.nvim_buf_is_valid(buf) then
          st.all = waiting_rows(ws)
          narrow(buf)
          render(buf)
        end
      end
      sidebar.refresh()
    end
    for _, cb in ipairs(cbs) do cb(ok) end
  end
  local opts = { quiet = true, silent = quiet, on_fail = function() finish(false) end }
  whoami(ws, function(uid)
    local now, matches = os.time(), {}
    local query = 'from:<@' .. uid .. '> after:' .. os.date('%Y-%m-%d', now - 8 * 86400)
    local function page(p)
      run(ws, { 'search', 'messages', query, '--limit', '100', '--page', tostring(p) }, function(data)
        vim.list_extend(matches, data.matches or {})
        if (tonumber(data.pages) or 1) > p and p < 3 then return page(p + 1) end
        local cands, rows, i = waiting.slack(matches, uid, now), {}, 0
        local function step()
          i = i + 1
          local c = cands[i]
          if not c then
            for key, ts in pairs(w.answered) do
              if now - (tonumber(ts) or 0) > 8 * 86400 then w.answered[key] = nil end
            end
            w.rows, w.at = rows, now
            cache.put('slack', ws, 'waiting', { rows = rows, at = now, answered = w.answered })
            save_names(ws)
            return finish(true)
          end
          local row = waiting_row(ws, c, uid)
          if w.answered[row.waiting] or waiting.dismissed(row.waiting) then return step() end
          local args = c.reply and { 'conversations', 'read', c.channel, '--thread-ts', c.thread_ts, '--limit', '200' } or
              { 'conversations', 'read', c.channel, '--oldest', unread_from(c.ts), '--limit', '100' }
          run(ws, args, function(d)
            if waiting.slack_answered(c, d.messages, uid) then w.answered[row.waiting] = c.ts else table.insert(rows, row) end
            step()
          end, { quiet = true, silent = quiet, on_fail = step })
        end
        step()
      end, opts)
    end
    page(1)
  end, function() finish(false) end)
end

-- waiting_refresh(done): who is waiting on you in every workspace, asked in the background (user/messages/watch,
-- every 15 minutes), then done(); nothing without slackcli or a workspace
function M.waiting_refresh(done)
  if vim.fn.executable('slackcli') == 0 then return done() end
  M.workspaces(function(found)
    local left = #found
    for _, ws in ipairs(found) do
      ask_waiting(ws, function()
        left = left - 1
        if left == 0 then done() end
      end, true)
    end
  end, true, done)
end

-- fetch(state, ok, fail, quiet[, set]): asks slackcli for the list's source and calls ok(rows, more) with the
-- rows (not sorted) and how many unread conversations weren't read; fail() after a failure, which run shows. It
-- touches no buffer, so reload (a list on screen) and prefetch (nothing on screen) both use it. set: the filters
-- on, for an unread list: with a kind filter (filters.types) Slack is asked for that kind alone, so the
-- conversations read (src.max) are all of that kind.
local function fetch(state, ok, fail, quiet, set)
  local ws = state.ws
  local src = sources[state.kind]
  if src and src.unread then
    local args = { 'conversations', 'unread', '--messages', '--max-conversations', tostring(src.max), '--limit', '50' }
    local types = filters.types(set)
    if types then vim.list_extend(args, { '--types', types }) end
    run(ws, args, function(data)
      absorb(ws, data, filters.kind(set))
      local rows, more = {}, 0
      for _, c in ipairs(data.unread_channels or {}) do
        if c.messages then
          -- each row keeps its conversation's kind and mentions, for the filters (conv_facts)
          for _, msg in ipairs(c.messages) do
            local row = row_of(msg, c.id, conversation_name(ws, c))
            row.dm, row.conv_mentions = is_dm(c), c.mention_count or 0
            table.insert(rows, row)
          end
        else
          more = more + 1
        end
      end
      ok(rows, more)
    end, { on_fail = fail, quiet = quiet })
  elseif state.kind == 'threads' then
    -- the threads come with any unread call; one group DM is the least it reads besides
    run(ws, { 'conversations', 'unread', '--messages', '--types', 'groups', '--max-conversations', '1', '--limit', '1' },
      function(data)
        absorb(ws, data, true)
        local rows = {}
        for _, t in ipairs((data.threads or {}).items or {}) do
          if t.root then table.insert(rows, row_of(t.root, t.channel_id, channel_name(ws, t.channel_id))) end
        end
        ok(rows)
      end, { on_fail = fail, quiet = quiet })
  elseif state.kind == 'saved' then
    run(ws, { 'saved', 'list', '--limit', '200' }, function(data)
      local rows = {}
      for _, item in ipairs(data.items or {}) do
        if item.message and item.todo_state ~= 'completed' then
          local channel = item.channel_id or item.channel
          table.insert(rows, row_of(item.message, channel, item.channel_name and '#' .. item.channel_name or channel))
        end
      end
      ok(rows)
    end, { on_fail = fail, quiet = quiet })
  elseif state.kind == 'waiting' then
    -- opened less than 15 minutes after the last ask (state.lazy, set by open): what that ask found
    local w, lazy = waits_of(ws), state.lazy
    state.lazy = nil
    if lazy and w.at and os.time() - w.at < 900 then return ok(waiting_rows(ws) or {}) end
    ask_waiting(ws, function(done) if done then ok(waiting_rows(ws) or {}) else fail() end end, quiet)
  elseif state.kind == 'scheduled' then
    -- nvim's own queue (user/slack/later: what Later keeps for nvim to send), then Slack's scheduled messages when
    -- the login allows (an app token; a browser session gets unsupported_auth_type, which isn't an error here)
    whoami(ws, function(uid)
      local rows = {}
      for i, m in ipairs(later_mod.list()) do
        if m.ws == ws then
          table.insert(rows, { channel = m.channel, cname = channel_name(ws, m.channel), ts = string.format('%d.%06d', m.at, i),
            user = uid, text = m.text or '', queued = m, post_at = m.at })
        end
      end
      run(ws, { 'messages', 'list-scheduled', '--limit', '100' }, function(data)
        for i, m in ipairs(data.scheduled_messages or {}) do
          table.insert(rows, { channel = m.channel_id, cname = channel_name(ws, m.channel_id),
            ts = string.format('%d.%06d', m.post_at or 0, 500 + i), user = uid, text = m.text or '',
            scheduled_id = m.scheduled_message_id, post_at = m.post_at })
        end
        ok(rows)
      end, { quiet = quiet, tolerate = { unsupported_auth_type = true }, on_fail = function() ok(rows) end })
    end)
  elseif state.kind == 'search' then
    run(ws, { 'search', 'messages', state.query, '--limit', '50', '--page', tostring(state.page) }, function(data)
      state.pages = data.pages
      local rows = {}
      for _, m in ipairs(data.matches or {}) do
        local ch = m.channel or {}
        local cname = ch.is_im and '@' .. who(ws, ch.user, ch.name) or '#' .. (ch.name or ch.id or '')
        table.insert(rows, row_of(m, ch.id, cname))
      end
      ok(rows)
    end, { on_fail = fail, quiet = quiet })
  else
    local args = { 'conversations', 'read', state.channel, '--limit', '50' }
    if state.latest[#state.latest] then vim.list_extend(args, { '--latest', state.latest[#state.latest] }) end
    run(ws, args, function(data)
      state.channel = data.channel_id or state.channel
      local rows = {}
      for _, msg in ipairs(data.messages or {}) do table.insert(rows, row_of(msg, state.channel, state.name)) end
      -- where the unread part starts, for render's line: only an unread channel has one; its read cursor is
      -- the summary's (an unread list's answer), else Slack's, from a mark-read that only says what it would do
      local conv_s = summary[ws] and summary[ws].convs[state.channel]
      state.last_read = conv_s and conv_s.last_read or nil
      if conv_s and not conv_s.last_read and rows[1] then
        run(ws, { 'conversations', 'mark-read', state.channel, '--ts', rows[1].ts, '--dry-run' }, function(d)
          local lr = d.payload and d.payload.previous_last_read
          if type(lr) ~= 'string' then return end
          conv_s.last_read, state.last_read = lr, lr
          for buf, st in pairs(lists) do if st == state and vim.api.nvim_buf_is_valid(buf) then render(buf) end end
        end, { quiet = true, on_fail = function() end })
      end
      ok(rows)
    end, { on_fail = fail, quiet = quiet })
  end
end

-- reload(buf[, on_done, quiet]): asks slackcli for the list's source again, keeping the cursor on the message
-- it was on (else its line), then calls on_done(). In a reader (R there), the thread is asked again instead. Every
-- list is newest first, as mail's are, whatever order slackcli gives. While it's asked, the list shows what it had (or its last answer, results) and the bar says
-- "refreshing"; one ask at a time. Rows an action took out meanwhile (state.dropped, by after) stay out of the
-- answer. quiet (the background refresh): no "slackcli …" message, and nothing said when one is running.
function M.reload(buf, on_done, quiet)
  buf = buf or vim.api.nvim_get_current_buf()
  if readers[buf] then return M.read(readers[buf].row, readers[buf].list, true, true) end
  local state = lists[buf]
  if not state then return end
  if state.loading then
    if not quiet then vim.notify('Still refreshing this list', vim.log.levels.INFO) end
    return
  end
  state.loading, state.dropped, state.asked = true, {}, os.time()
  render(buf)
  -- an unread list asks for the kind the filters want; an answer prefetch is bringing (pending) is of every kind
  local key = result_key(state)
  local set = whole(state) and not (key and pending[key]) and on_of(state.ws) or nil
  local function fail()
    state.loading, state.want_group = false, nil
    if vim.api.nvim_buf_is_valid(buf) then render(buf) end
    if state.again then
      state.again = nil
      M.reload(buf, nil, true)
    end
  end
  local function done(rows, more)
    state.loading = false
    if not vim.api.nvim_buf_is_valid(buf) then return end
    rows = vim.tbl_filter(function(row)
      local id = row_id(row)
      return not state.dropped[id] and not state.acting[id]
    end, rows)
    local soonest = sources[state.kind] and sources[state.kind].ascending
    table.sort(rows, function(a, b)
      if soonest then return (tonumber(a.ts) or 0) < (tonumber(b.ts) or 0) end
      return (tonumber(a.ts) or 0) > (tonumber(b.ts) or 0)
    end)
    -- the message under each window's cursor, to put it back on after the rows change
    local at = {}
    for _, w in ipairs(vim.fn.win_findbuf(buf)) do
      local row = state.rows[vim.api.nvim_win_get_cursor(w)[1]]
      if row then at[w] = row.channel .. '/' .. row.ts end
    end
    state.all, state.more, state.types = rows, more, filters.types(set)
    narrow(buf)
    -- what is kept for the next time the list opens is the answer of every kind
    if not state.types then remember(state, rows, more) end
    render(buf)
    state.want_group = nil
    sidebar.refresh()
    for w, id in pairs(at) do
      for i, row in ipairs(state.rows) do
        if row.channel .. '/' .. row.ts == id then vim.api.nvim_win_set_cursor(w, { i, 0 }) end
      end
    end
    look.paint(buf)
    lookup(state.ws, rows, function() if vim.api.nvim_buf_is_valid(buf) then render(buf) end end)
    if on_done then on_done() end
    -- again: asked for meanwhile; stale: a filter was switched while Slack was asked
    if state.again or stale(state) then
      state.again = nil
      M.reload(buf, nil, true)
    end
  end
  if key and pending[key] then
    table.insert(pending[key], { done, fail })
  else
    fetch(state, done, fail, quiet, set)
  end
end

-- reload_soon(buf): the list asked again once the ask that is running, if any, is over
local function reload_soon(buf)
  local state = lists[buf]
  if not state then return end
  if state.loading then state.again = true else M.reload(buf, nil, true) end
end

-- refresh_every: how often a list on screen is asked again by itself, in seconds. The timer looks once a
-- minute and reloads (quietly) each list shown in a window whose last ask is older than that; a list nobody
-- sees isn't asked, as each ask costs about 100 Slack calls. Started by the first list opened (open). The
-- waiting list isn't: the watching nvim asks for it every 15 minutes and it is drawn again then (ask_waiting).
local refresh_every = 300
local refresher

local function start_refresher()
  if refresher then return end
  refresher = vim.uv.new_timer()
  refresher:start(60000, 60000, vim.schedule_wrap(function()
    for buf, state in pairs(lists) do
      if vim.api.nvim_buf_is_valid(buf) and #vim.fn.win_findbuf(buf) > 0 and not state.loading and
          state.kind ~= 'waiting' and os.time() - (state.asked or 0) >= refresh_every then
        M.reload(buf, nil, true)
      end
    end
    sidebar.tick()
  end))
end

local ws_names

-- workspaces(on_done[, silent]): calls on_done(names) with the workspaces slackcli is logged in to, the default
-- first; asked once per nvim. silent: none logged in is no error to show (the start-up prefetch).
function M.workspaces(on_done, silent, on_fail)
  if ws_names then return on_done(ws_names) end
  run(nil, { 'auth', 'list' }, function(data)
    local found = {}
    for _, w in ipairs(data.workspaces or {}) do
      if w.is_default then table.insert(found, 1, w.profile) else table.insert(found, w.profile) end
      ws_labels[w.profile] = w.workspace_name
    end
    if #found == 0 then
      if on_fail then on_fail() end
      if silent then return end
      vim.notify('No Slack workspace: slackcli auth parse-curl --from-clipboard --login --secret-backend keychain (docs/slack.md, "Once per Mac")',
        vim.log.levels.ERROR)
      return
    end
    ws_names = found
    on_done(found)
  end, { quiet = true, on_fail = on_fail })
end

-- prefetch_started: the prefetch runs once per nvim
local prefetch_started = false

-- prefetch_wanted: the first list opened in this nvim asks for the prefetch (M.prefetch decides whether it runs)
local prefetch_wanted = false

-- blank(ws, kind, arg): the state of a list that holds nothing yet; kind and arg as open takes them
local function blank(ws, kind, arg)
  return { ws = ws, kind = kind, key = kind == 'channel' and arg.id or kind == 'search' and arg or kind, rows = {}, all = {},
    latest = {}, dropped = {}, acting = {}, channel = kind == 'channel' and arg.id or nil,
    name = kind == 'channel' and arg.name or nil, query = kind == 'search' and arg or nil,
    page = kind == 'search' and 1 or nil }
end

-- open(ws, kind[, arg, title]): a list in a tab of its own, or in the window of this tab that already shows one:
-- kind one of sources, search (arg the query) or channel (arg { id, name }: an id, or a #name slackcli looks up);
-- title, a view's name, goes in its bar; focus, a message as row_id names it, which the cursor goes to and the
-- reader opens once the list is there (in a channel, on an older page when need be; in_channel); group (a
-- triage list's group: read, task, decide, none), the cursor goes to its first row once the list has rows, once
function M.open(ws, kind, arg, title, focus, group)
  if not ws then return M.workspaces(function(found) M.open(found[1], kind, arg, title, focus, group) end) end
  local win
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if lists[vim.api.nvim_win_get_buf(w)] then win = w end
  end
  local cur = vim.api.nvim_get_current_buf()
  local empty = vim.api.nvim_buf_get_name(cur) == '' and not vim.bo[cur].modified and
      vim.api.nvim_buf_line_count(cur) <= 1 and vim.api.nvim_buf_get_lines(cur, 0, 1, false)[1] == ''
  if win then vim.api.nvim_set_current_win(win) elseif not empty then vim.cmd.tabnew() end
  local key = kind == 'channel' and arg.id or kind == 'search' and arg or kind
  local buf
  for b, st in pairs(lists) do
    if st.ws == ws and st.kind == kind and (st.key == key) then buf = b end
  end
  if not buf then
    local name = 'slack://' .. ws .. '/' .. (kind == 'channel' and arg.name or kind == 'search' and 'search/' .. arg or kind)
    local stale = vim.fn.bufnr('^' .. vim.fn.escape(name, '^$.*~[]\\') .. '$')
    if stale ~= -1 and not lists[stale] then pcall(vim.api.nvim_buf_delete, stale, { force = true }) end
    buf = vim.api.nvim_create_buf(false, true)
    pcall(vim.api.nvim_buf_set_name, buf, name)
    vim.bo[buf].filetype = 'slack'
    vim.bo[buf].bufhidden = 'hide'
    lists[buf] = blank(ws, kind, arg)
    vim.api.nvim_create_autocmd('BufWipeout', { buffer = buf, callback = function() lists[buf] = nil end })
    -- back in a window (Ctrl-o after gc, :b): its bar, status line and options again, once user/messages/look
    -- has let the window go
    vim.api.nvim_create_autocmd('BufWinEnter', { buffer = buf, callback = function()
      vim.schedule(function()
        if not (lists[buf] and vim.api.nvim_buf_is_valid(buf)) then return end
        for _, w in ipairs(vim.fn.win_findbuf(buf)) do
          vim.wo[w].cursorline, vim.wo[w].wrap, vim.wo[w].number, vim.wo[w].relativenumber = true, false, false, false
          vim.wo[w].fillchars = 'eob: '
        end
        render(buf)
        look.paint(buf)
      end)
    end })
    require('user.slack.keymaps').list_keys(buf)
    if sources[kind] and sources[kind].triage then
      triage.select_keys(buf, function() return lists[buf] and lists[buf].groups end)
    end
  end
  lists[buf].title = title
  lists[buf].want_group = sources[kind] and sources[kind].triage and group or nil
  lists[buf].lazy = kind == 'waiting' or nil
  local last = #lists[buf].all == 0 and last_answer(lists[buf])
  if last then lists[buf].all, lists[buf].more = last.rows, last.more end
  -- the filters may have changed while the list was out of sight
  narrow(buf)
  local old = vim.api.nvim_get_current_buf()
  -- the list this window showed takes its reader with it; a jump to a message leaves a mark, so Ctrl-o comes
  -- back to that list
  if old ~= buf and lists[old] then close_reader(old) end
  if focus and old ~= buf then vim.cmd("normal! m'") end
  vim.api.nvim_win_set_buf(0, buf)
  if old ~= buf and vim.api.nvim_buf_get_name(old) == '' and not vim.bo[old].modified and
      vim.api.nvim_buf_line_count(old) <= 1 then
    pcall(vim.api.nvim_buf_delete, old, {})
  end
  vim.wo.cursorline, vim.wo.wrap, vim.wo.number, vim.wo.relativenumber = true, false, false, false
  vim.wo.fillchars = 'eob: '
  start_refresher()
  sidebar.show()
  -- focus: at once when the last answer, shown while Slack is asked, has the message; else once Slack answered.
  -- A channel whose newest page doesn't have it is read again as the page that ends with it, as ]] pages back
  -- (Slack's --latest leaves its own time out, so a microsecond after it).
  local function go()
    for i, row in ipairs(lists[buf] and lists[buf].rows or {}) do
      -- (the last answer's rows may not be drawn yet: then once Slack answered)
      if row_id(row) == focus and i <= vim.api.nvim_buf_line_count(buf) then
        for _, w in ipairs(vim.fn.win_findbuf(buf)) do vim.api.nvim_win_set_cursor(w, { i, 0 }) end
        M.read(row, buf)
        return true
      end
    end
  end
  local function go_or_page()
    if go() or kind ~= 'channel' or not lists[buf] or #lists[buf].latest > 0 then return end
    local sec, us = focus:match('/(%d+)%.(%d+)$')
    if not sec then return end
    us = tonumber(us) + 1
    lists[buf].latest = { us > 999999 and (tonumber(sec) + 1) .. '.000000' or string.format('%s.%06d', sec, us) }
    M.reload(buf, go)
  end
  M.reload(buf, focus and not go() and go_or_page or nil)
  require('user.messages.watch').start()
  if not prefetch_wanted then
    prefetch_wanted = true
    vim.defer_fn(function() M.prefetch() end, 5000)
  end
end

-- views_file: this Mac's views (setup_machine makes it from config/machine/slack-views.lua); starting_views:
-- that starting set in the repo, found from this file's real path, used while this Mac has none
local views_file = vim.fn.expand('~/.config/dotfiles/slack-views.lua')
local starting_views = vim.fn.fnamemodify(vim.fn.resolve(debug.getinfo(1, 'S').source:sub(2)), ':h:h:h:h:h:h') ..
    '/config/machine/slack-views.lua'

-- views(found): the saved views of the workspaces in found, each { name, ws, source }, one per workspace for a
-- view of every workspace ('*'), in the file's order; read each time, so gS's and a hand edit show at once. A
-- file that doesn't load is reported and gives none. The ones whose source is a filter (filters.split) are
-- the sidebar's switches, not lists.
views = function(found)
  local file = vim.fn.filereadable(views_file) == 1 and views_file or starting_views
  local ok, all = pcall(dofile, file)
  if not ok or type(all) ~= 'table' then
    vim.notify(vim.fn.fnamemodify(file, ':~') .. ': ' .. (ok and 'returns no list' or tostring(all)), vim.log.levels.ERROR)
    return {}
  end
  local out = {}
  for _, ws in ipairs(found) do
    for _, v in ipairs(all) do
      if type(v) == 'table' and (v[2] == '*' or v[2] == ws) then table.insert(out, { name = v[1], ws = ws, source = v[3] }) end
    end
  end
  return out
end

-- open_filter(ws, source): :Slack DMs, `slack DMs`, ;# on a filter: the unread list with that filter alone on
-- (defined with the sidebar's switches, below)
local open_filter

-- open_source(ws, source[, title]): the list a source names, as :Slack and a view take it: one of sources
-- (unread without one), a filter's source (dms, channels, mentions: the unread list with it alone on), a
-- #channel, a conversation's id (C…, D…, G…), else a search; group: see M.open
local function open_source(ws, source, title, group)
  source = vim.trim(source or '')
  if source == '' then source = 'unread' end
  if filters.is_filter(source) then return open_filter(ws, source) end
  if sources[source] then return M.open(ws, source, nil, title, nil, group) end
  if source:match('^#[^%s]+$') then return M.open(ws, 'channel', { id = source, name = source }, title) end
  if source:match('^[CDG][A-Z0-9]+$') then
    return M.open(ws, 'channel', { id = source, name = channel_name(ws, source) }, title)
  end
  M.open(ws, 'search', source, title)
end

-- command(args): :Slack's arguments, [<workspace>] [<view> | <source>]: the workspace when the first one names
-- one; then one of its views by name (a filter's: the unread list with that filter alone on), else a source
-- (open_source): unread (without more), channels, dms, mentions, threads, saved, a #channel or a search
function M.command(args)
  M.workspaces(function(found)
    local ws = (args[1] and vim.tbl_contains(found, args[1])) and table.remove(args, 1) or found[1]
    local rest = vim.trim(table.concat(args, ' '))
    for _, v in ipairs(views({ ws })) do
      if v.name == rest then return open_source(ws, v.source, v.name) end
    end
    open_source(ws, rest)
  end)
end

-- The sidebar's provider (user/messages/sidebar). Its Filters are the views whose source is a filter, each a
-- switch (● on, ○ off; Enter flips it, the focus stays) with the number of unread conversations it leaves (on)
-- or would leave (off); its Triage is the unread conversations by what inbox_triage suggested (the summary's,
-- keyed as the triage list keys them) and the todo view; Views the other views (but triage's and todo), each
-- with the number of unread conversations it would list where the summary says (unread, a channel's own); then
-- the unread channels and DMs, each with its count (@n: mentions of you). The Triage counts, the unread view's
-- and the conversations listed follow the filters that are on. Nothing here asks Slack for a
-- list: the counts are the last unread answer, any list's (absorb), and when none has come (the list is a
-- channel, a search) one cheap call without the messages asks for it, again every 5 minutes (tick) and on R.

-- tab_list(): the list shown in this tab: its buffer, state and window
local function tab_list()
  for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local buf = vim.api.nvim_win_get_buf(w)
    if lists[buf] then return buf, lists[buf], w end
  end
end

-- target(source): the kind and key open makes the list of a source with, to tell which view is the one shown;
-- a filter's source opens the unread list
local function target(source)
  source = vim.trim(source or '')
  if source == '' or filters.is_filter(source) then source = 'unread' end
  if sources[source] then return source, source end
  if source:match('^#[^%s]+$') or source:match('^[CDG][A-Z0-9]+$') then return 'channel', source end
  return 'search', source
end

-- prefetch(): the lists of this Mac's views asked for in the background and kept in the messages cache, one
-- after another (slackcli is rate limited), so they open at once. It runs in an nvim with a UI (not headless)
-- that the shell's `slack` or :Slack opened, or that started with neither files nor a pipe (user/slack/config
-- asks at VimEnter), holding the cache's prefetch lock, so only one nvim at a time asks (a lock of a dead nvim or
-- older than 15 minutes is taken over), and with vim.g.slack_prefetch not false. A view whose list is open is
-- left to it; a list opened while its view is asked takes that answer (pending). A failure (shown by run) stops
-- the rest. Does nothing without slackcli or a logged-in workspace.
function M.prefetch()
  if #vim.api.nvim_list_uis() > 0 and vim.fn.executable('slackcli') == 1 then M.start_later() end
  if prefetch_started or vim.g.slack_prefetch == false then return end
  if #vim.api.nvim_list_uis() == 0 or vim.fn.executable('slackcli') == 0 then return end
  prefetch_started = true
  if not cache.lock('slack', 'prefetch') then return end
  M.workspaces(function(found)
    local queue, seen = {}, {}
    for _, v in ipairs(views(found)) do
      local kind, key = target(v.source)
      local id = v.ws .. '\0' .. kind .. '\0' .. key
      -- the scheduled list needs an app token and changes only when you schedule: asked when it is opened
      if not seen[id] and kind ~= 'scheduled' then
        seen[id] = true
        table.insert(queue, { ws = v.ws, kind = kind, key = key })
      end
    end
    local function finish() cache.unlock('slack', 'prefetch') end
    local function nxt()
      local item = table.remove(queue, 1)
      if not item then return finish() end
      for _, st in pairs(lists) do
        if st.ws == item.ws and st.kind == item.kind and st.key == item.key then return nxt() end
      end
      local arg
      if item.kind == 'channel' then
        arg = { id = item.key, name = item.key:match('^#') and item.key or channel_name(item.ws, item.key) }
      elseif item.kind == 'search' then
        arg = item.key
      end
      local state = blank(item.ws, item.kind, arg)
      local key = result_key(state)
      pending[key] = {}
      fetch(state, function(rows, more)
        local ok, err = pcall(function()
          table.sort(rows, function(a, b) return (tonumber(a.ts) or 0) > (tonumber(b.ts) or 0) end)
          local waiting = pending[key]
          pending[key] = nil
          if #waiting > 0 then
            for _, w in ipairs(waiting) do w[1](rows, more) end -- the lists' own reload keeps it
          else
            local open = false
            for _, st in pairs(lists) do
              open = open or (st.ws == item.ws and st.kind == item.kind and st.key == item.key)
            end
            if not open then remember(state, rows, more) end
          end
        end)
        if not ok then
          -- one that threw leaves nothing waiting and the lock let go
          pending[key] = nil
          vim.notify('Slack prefetch: ' .. tostring(err), vim.log.levels.ERROR)
          return finish()
        end
        nxt()
      end, function()
        local waiting = pending[key]
        pending[key] = nil
        for _, w in ipairs(waiting) do w[2]() end
        finish()
      end, true)
    end
    nxt()
  end, true, function() cache.unlock('slack', 'prefetch') end)
end

-- asking[ws] is true while the counts are asked
local asking = {}

-- ask_counts(ws): conversations unread without the messages, taken into the summary
local function ask_counts(ws)
  if asking[ws] then return end
  asking[ws] = true
  run(ws, { 'conversations', 'unread', '--fields', 'id,name,user,mention_count,has_unreads,unread_count,is_im,is_mpim' },
    function(data)
      asking[ws] = nil
      absorb(ws, data)
    end, { quiet = true, on_fail = function()
      asking[ws] = nil
      summary[ws] = summary[ws] or { convs = {} }
      summary[ws].failed = true
      sidebar.refresh()
    end })
end

-- ask_missing(): the counts of each workspace nothing has brought yet, unless the list on the right will
local function ask_missing()
  local _, cur = tab_list()
  for _, ws in ipairs(ws_names or (cur and { cur.ws }) or {}) do
    if not (summary[ws] and summary[ws].at) and not (cur and cur.ws == ws and whole(cur)) then ask_counts(ws) end
  end
end

function sidebar.refresh() require('user.messages.sidebar').refresh('slack') end

-- show([toggle]): the sidebar in this tab, shown when the tab opens a list; ,e toggles it
function sidebar.show(toggle)
  local bars = require('user.messages.sidebar')
  if toggle then bars.toggle('slack', sidebar) else bars.show('slack', sidebar) end
  if bars.shown('slack') then ask_missing() end
end

-- tick(): with the sidebar open, the counts again when 5 minutes old, unless an unread list is asking
function sidebar.tick()
  if not require('user.messages.sidebar').shown('slack') then return end
  for _, ws in ipairs(ws_names or {}) do
    local busy = false
    for _, st in pairs(lists) do busy = busy or (st.ws == ws and st.loading and sources[st.kind] and sources[st.kind].unread) end
    if not busy and os.time() - ((summary[ws] or {}).at or 0) >= refresh_every then ask_counts(ws) end
  end
end

-- title(): the sidebar's top line; "as of 14:02" while the counts are the cached ones and slackcli asks again
function sidebar.title()
  local _, cur = tab_list()
  local old
  for _, ws in ipairs(ws_names or (cur and { cur.ws }) or {}) do
    local s = restore(ws)
    if s and s.saved and not s.at then old = math.min(old or s.saved, s.saved) end
  end
  -- the sidebar is 30 columns: the time takes the workspace's place
  if old then return 'Slack: as of ' .. os.date('%H:%M', old) end
  return 'Slack' .. (cur and #(ws_names or {}) < 2 and (': ' .. label(cur.ws)) or '')
end

-- badge(c): a conversation's count as the sidebar writes it: 3, 3+ (more unread than read), • (unread, count
-- not known), with @n for mentions; a DM with mentions shows only @n (every message in it is for you)
local function badge(c)
  if c.dm and c.mentions > 0 then return '@' .. c.mentions end
  local text = c.count and (c.count .. (c.more and '+' or '')) or nil
  if c.mentions > 0 then text = (text and (text .. ' ') or '') .. '@' .. c.mentions end
  return text or '•'
end

-- view_badge(s, kind, key, set): the unread count of a view, from the summary s (fresh or cached): the
-- conversations it would list, the unread list's under the filters on (set); nil where it isn't known (a
-- search, saved) or is none
local function view_badge(s, kind, key, set)
  if not s or not (s.at or s.saved) then return nil end
  if kind == 'threads' then
    local t = s.threads or {}
    if (t.mention_count or 0) > 0 then return '@' .. t.mention_count, true end
    return t.has_unreads and '•' or nil
  end
  local n = 0
  for _, c in pairs(s.convs) do
    if (kind == 'unread' and filters.passes(c, set)) or (kind == 'channel' and (c.id == key or c.name == key)) then
      n = n + 1
    end
  end
  if n == 0 then return nil end
  return tostring(n)
end

-- filter_badge(s, f): a filter's count, from the summary s: the unread conversations it alone leaves (DMs: the
-- unread DMs), the same whether it or any other is on, so the numbers stay put while you switch; what the
-- filters on leave together is the unread view's count and the list's bar. In the mentions' colour for
-- mentions. Nil before the summary has come, or for none.
local function filter_badge(s, f)
  if not s or not (s.at or s.saved) then return nil end
  local alone = { [f.source] = true }
  local n = 0
  for _, c in pairs(s.convs) do
    if filters.passes(c, alone) then n = n + 1 end
  end
  if n == 0 then return nil end
  return tostring(n), f.source == 'mentions'
end

-- flip(ws, source), refilter(ws), open_filter(ws, source): the switches. flip is Enter on one in the sidebar:
-- on or off (DMs and channels: one of the two, filters.flip), and every list of the workspace narrowed again
-- from what it has (refilter; a reader whose message the filters now hide closes), then the sidebar drawn again.
-- Slack is asked only by an unread list whose answer doesn't serve the filters on now (stale: it has one kind
-- and another is wanted, or it left conversations unread and a kind is wanted), quietly, after it is narrowed.
-- open_filter sets the one filter alone on and opens the unread list.
local function refilter(ws)
  for buf, st in pairs(lists) do
    if st.ws == ws and vim.api.nvim_buf_is_valid(buf) then
      -- one that is asking looks again when its answer comes (reload)
      local ask = not st.loading and stale(st)
      -- a list of one kind that now wants another shows the last answer of every kind while Slack is asked
      local last = ask and st.types and last_answer(st)
      if last then st.all, st.more, st.types = last.rows, last.more, nil end
      narrow(buf)
      local r = st.reader and readers[st.reader]
      if r then
        local id, kept = row_id(r.row), false
        for _, row in ipairs(st.rows) do kept = kept or row_id(row) == id end
        if not kept then close_reader(buf) end
      end
      render(buf)
      if ask then M.reload(buf, nil, true) end
    end
  end
  sidebar.refresh()
end

local function flip(ws, source)
  on[ws] = filters.flip(on[ws], source)
  refilter(ws)
end

-- narrow(buf): state.rows from state.all and the filters that are on, in nvim: in the unread and triage lists
-- the rows of the conversations filters.passes leaves (a conversation whole or not at all, so e, which marks a
-- whole conversation read, never touches a row that is hidden), and all of them in every other list or with no
-- filter on.
narrow = function(buf)
  local state = lists[buf]
  if not state then return end
  state.all = state.all or state.rows
  local set = filters.takes(state.kind) and on_of(state.ws) or {}
  if not next(set) then
    state.rows = state.all
  else
    state.rows = vim.tbl_filter(function(r) return filters.passes(conv_facts(state.ws, r), set) end, state.all)
  end
end

open_filter = function(ws, source)
  on[ws] = { [source] = true }
  M.open(ws, 'unread')
  refilter(ws)
end

-- sections(): the sidebar's sections: every workspace's Filters, Triage and Views first, then each workspace's
-- channel groups, Channels and DMs (a workspace's name prefixes the sections' names when there are several).
-- Those have orders and a search (sidebar.view): mentions first (then by name), most unread, name; a search
-- matches the conversation's full name. No `newest`: a conversation of the summary carries no time of its newest
-- message. With filters on, they list only the conversations the filters leave (filters.passes), the word
-- groups made from every unread channel first, so a group doesn't split or merge when a filter changes: a word's
-- section the filters empty goes, Channels and DMs stay with a dim note (`hidden by the filters` when the kind
-- filter leaves the other kind, else `none left by the filters`), so the sidebar keeps its shape.
function sidebar.sections()
  local _, cur = tab_list()
  local found = ws_names or (cur and { cur.ws }) or {}
  local bars = require('user.messages.sidebar')
  local out = {}
  local function name(ws, n) return #found > 1 and (ws .. ': ' .. n) or n end
  for _, ws in ipairs(found) do
    local s = restore(ws)
    local set = on_of(ws)
    -- view_entry(v): a view's entry, marked current when its list is the one on the right
    local function view_entry(v)
      local kind, key = target(v.source)
      local text, mentions = view_badge(s, kind, key, set)
      return { id = 'view\0' .. ws .. '\0' .. v.name, text = v.name, badge = text, mentions = mentions,
        unread = text ~= nil, open = function() open_source(ws, v.source, v.name) end,
        current = cur ~= nil and cur.ws == ws and cur.kind == kind and cur.key == key and
            (cur.title == nil or cur.title == v.name) }
    end
    local fs, rest = filters.split(views({ ws }))
    local switches = {}
    for _, f in ipairs(fs) do
      local is_on = set[f.source] == true
      local text, mentions = filter_badge(s, f)
      table.insert(switches, { id = 'filter\0' .. ws .. '\0' .. f.name, text = (is_on and '● ' or '○ ') .. f.name,
        badge = text, mentions = mentions, unread = is_on, stay = true, open = function() flip(ws, f.source) end })
    end
    -- without a filter's view there is nothing to switch: the note says where one comes from (docs: "Views")
    table.insert(out, { name = name(ws, 'Filters'), entries = switches,
      note = #fs == 0 and 'none: a dms or mentions view' or nil })
    local entries, todo, tview = {}, nil, nil
    for _, v in ipairs(rest) do
      if target(v.source) == 'triage' then
        tview = tview or v
      elseif v.name == 'todo' then
        todo = todo or v
      else
        table.insert(entries, view_entry(v))
      end
    end
    local keys = {}
    for _, c in pairs(s and s.convs or {}) do
      if filters.passes(c, set) then table.insert(keys, triage.key_slack(ws, c.id)) end
    end
    local group_entries = triage.entries(triage.counts(keys),
      function(kind) return 'triage\0' .. ws .. '\0' .. kind end,
      function(kind) open_source(ws, 'triage', tview and tview.name or 'triage', kind) end)
    if todo then table.insert(group_entries, view_entry(todo)) end
    -- who is waiting on you: the waiting list, how many, and how many of them over 3 days
    local wrows = waiting_rows(ws)
    if wrows then
      local now = os.time()
      table.insert(group_entries, waiting.entry(vim.tbl_map(function(r) return now - (tonumber(r.ts) or now) end, wrows),
        'waiting\0' .. ws, function() M.open(ws, 'waiting') end, cur ~= nil and cur.ws == ws and cur.kind == 'waiting'))
    end
    table.insert(out, { name = name(ws, 'Triage'), note = triage.note(), entries = group_entries })
    if #entries > 0 then table.insert(out, { name = name(ws, 'Views'), entries = entries }) end
  end
  for _, ws in ipairs(found) do
    local s = restore(ws)
    local set = on_of(ws)
    local function name(n) return #found > 1 and (ws .. ': ' .. n) or n end
    local lists_of = { channels = {}, dms = {} }
    for _, c in pairs(s and s.convs or {}) do table.insert(lists_of[c.dm and 'dms' or 'channels'], c) end
    local note
    if not (s and (s.at or s.saved)) then note = (s and s.failed) and 'not loaded: R tries again' or 'loading…' end
    -- channels whose names start with the same word, three or more (#alert-…, #ext-…), get a section of their
    -- own, named for the word, their entries without it, so the part that tells them apart fits the 30 columns
    local by_word, parts = {}, {}
    for _, c in ipairs(lists_of.channels) do
      local word = c.name:match('^(#[^-]+%-)[^-]')
      if word then by_word[word] = (by_word[word] or 0) + 1 end
    end
    local grouped = {}
    for _, c in ipairs(lists_of.channels) do
      local word = c.name:match('^(#[^-]+%-)[^-]')
      if word and by_word[word] >= 3 then
        grouped[word] = grouped[word] or {}
        table.insert(grouped[word], c)
      end
    end
    local words = vim.tbl_keys(grouped)
    table.sort(words)
    for _, word in ipairs(words) do table.insert(parts, { grouped[word], word, word }) end
    table.insert(parts, { vim.tbl_filter(function(c)
      local word = c.name:match('^(#[^-]+%-)[^-]')
      return not (word and grouped[word])
    end, lists_of.channels), 'Channels' })
    table.insert(parts, { lists_of.dms, 'DMs', nil, true })
    -- the kind filter on alone leaves only one kind of conversation
    local only_dms, only_channels = set.dms and not set.channels, set.channels and not set.dms
    for _, part in ipairs(parts) do
      local prefix, is_dms = part[3], part[4]
      local cs = vim.tbl_filter(function(c) return filters.passes(c, set) end, part[1])
      local unfiltered = #part[1]
      local hidden = (is_dms and only_channels) or (not is_dms and only_dms)
      local filtered_note = unfiltered > 0 and #cs == 0 and
          (hidden and 'hidden by the filters' or 'none left by the filters') or nil
      -- a word's section the filters empty goes; Channels and DMs stay, with the note
      if not (prefix and filtered_note) then
        local orders = { 'mentions first', 'most unread', 'name' }
        local key = 'convs\0' .. ws .. '\0' .. part[2]
        local v = bars.view('slack', key, orders)
        local by_name = bars.by(function(c) return c.name:lower() end)
        local by_mentions = bars.by(function(c) return c.mentions > 0 and 1 or 0 end, true)
        local comparators = ({
          ['mentions first'] = { by_mentions, by_name },
          ['most unread'] = { bars.by(function(c) return c.count or 0 end, true), by_mentions, by_name },
          ['name'] = { by_name },
        })[v.order]
        cs = bars.narrow(bars.sort(cs, comparators), v.search, function(c) return c.name end)
        local section = { name = name(part[2]), key = key, orders = orders,
          note = note or (unfiltered == 0 and 'nothing unread' or nil) or filtered_note, entries = {} }
        for _, c in ipairs(cs) do
          local text = prefix and c.name:sub(#prefix + 1) or c.name
          table.insert(section.entries, { id = 'conv\0' .. ws .. '\0' .. c.id, text = text, badge = badge(c),
            mentions = c.mentions > 0, unread = true,
            open = function() M.open(ws, 'channel', { id = c.id, name = c.name }) end,
            current = cur ~= nil and cur.ws == ws and cur.kind == 'channel' and cur.key == c.id })
        end
        table.insert(out, section)
      end
    end
  end
  return out
end

-- reload(): R in the sidebar: the counts again: by reloading the list on the right when it is the one that
-- brings them (it also has the messages, so the counts stay numbers), else in a call of their own; and who is
-- waiting on you
function sidebar.reload()
  local buf, cur = tab_list()
  for _, ws in ipairs(ws_names or (cur and { cur.ws }) or {}) do
    if cur and cur.ws == ws and whole(cur) then M.reload(buf) else ask_counts(ws) end
    ask_waiting(ws, function() end)
  end
end

-- close(): q in the sidebar: the tab's list closes, and the tab with it
function sidebar.close()
  local _, _, win = tab_list()
  if not win then return end
  vim.api.nvim_set_current_win(win)
  M.close()
end

-- sidebar_toggle(): ,e in a list or reader: shows the sidebar and moves into it, or hides it
function M.sidebar() sidebar.show(true) end

-- me[ws]: your user id in the workspace (slackcli auth whoami), asked once per nvim, so - lists only yours and the
-- reader marks your reactions
local me = {}

-- whoami(ws, on_done[, on_fail]): calls on_done(your user id in the workspace), else on_fail()
whoami = function(ws, on_done, on_fail)
  if me[ws or ''] then return on_done(me[ws or '']) end
  run(ws, { 'auth', 'whoami' }, function(data)
    if not data.user_id then
      vim.notify('slackcli auth whoami gave no user', vim.log.levels.ERROR)
      return on_fail and on_fail()
    end
    me[ws or ''], handle[ws or ''] = data.user_id, data.user
    on_done(data.user_id)
  end, { quiet = true, on_fail = on_fail })
end

-- lookup(ws, rows, on_found): the people a list can't name yet, asked of Slack one at a time and kept with the
-- other names (names, the cache's names key), so each is asked once: a sender or a mention (<@U…>) never seen in
-- an answer's users (Later's answer carries none), as `users info`; a DM shown by its id (#D…), as the person in
-- it who isn't you (`conversations members list`), kept under the DM's id as @name. Ids Slack refused stay ids
-- until nvim starts again. on_found() once any was found, to draw the list again.
local asked = {}
lookup = function(ws, rows, on_found)
  load_names(ws)
  names[ws], asked[ws] = names[ws] or {}, asked[ws] or {}
  local known, todo = names[ws], {}
  local function want(id, kind)
    if id and not known[id] and not asked[ws][id] then
      asked[ws][id] = true
      table.insert(todo, { id = id, kind = kind })
    end
  end
  local groups = false
  for _, row in ipairs(rows) do
    groups = groups or (row.cname or ''):match('^#?mpdm%-') ~= nil
    if type(row.user) == 'string' and row.user:match('^[UW]') then want(row.user, 'user') end
    for id in tostring(row.text or ''):gmatch('<@([UW][%w]+)') do want(id, 'user') end
    if row.channel:match('^D') and channel_name(ws, row.channel) == row.channel then want(row.channel, 'dm') end
  end
  -- your handle, to leave you out of group DMs' names
  if groups and not handle[ws] then whoami(ws, on_found) end
  if #todo == 0 then return end
  local found = false
  local function step(i)
    local item = todo[i]
    if not item then
      save_names(ws)
      if found then on_found() end
      return
    end
    local function next_one() step(i + 1) end
    if item.kind == 'user' then
      run(ws, { 'users', 'info', item.id, '--fields', 'id,name,real_name' }, function(u)
        local name = (u.real_name and u.real_name ~= '') and u.real_name or u.name
        if name then known[item.id], names_dirty[ws], found = name, true, true end
        next_one()
      end, { quiet = true, on_fail = next_one })
    else
      whoami(ws, function(mine)
        run(ws, { 'conversations', 'members', 'list', item.id }, function(data)
          -- your DM with yourself has only you in it
          if #(data.members or {}) == 1 and data.members[1] == mine then
            known[item.id], names_dirty[ws], found = '@you', true, true
          end
          for _, uid in ipairs(data.members or {}) do
            if uid ~= mine then
              -- the person's name, asked first when it isn't known
              local function keep() if known[uid] then known[item.id], names_dirty[ws], found = '@' .. known[uid], true, true end end
              if known[uid] then keep() return next_one() end
              asked[ws][uid] = true
              return run(ws, { 'users', 'info', uid, '--fields', 'id,name,real_name' }, function(u)
                local name = (u.real_name and u.real_name ~= '') and u.real_name or u.name
                if name then known[uid] = name end
                keep()
                next_one()
              end, { quiet = true, on_fail = next_one })
            end
          end
          next_one()
        end, { quiet = true, on_fail = next_one })
      end)
    end
  end
  step(1)
end

-- context(): what an action acts on: { list, ws, row (the list's row), msg (the message itself: in a reader,
-- the one on the cursor's line, maybe a reply in the row's thread), reader (the list's reader buffer or nil) }
local function context(strict)
  local buf = vim.api.nvim_get_current_buf()
  local reader = readers[buf]
  local list = reader and reader.list or buf
  local state = lists[list]
  if not state then return nil end
  if state.kind == 'scheduled' then
    vim.notify("These messages haven't been sent yet: dd cancels one, E edits one nvim holds, R asks Slack again", vim.log.levels.INFO)
    return nil
  end
  local row, msg
  if reader then
    row = reader.row
    local line = vim.fn.line('.')
    while line > 0 and not reader.at[line] do line = line - 1 end
    msg = reader.at[line] and reader.msgs[reader.at[line]]
    if not msg and strict then
      vim.notify('Put the cursor on a message', vim.log.levels.INFO)
      return nil
    end
    msg = msg or reader.msgs[1]
    msg = msg and vim.tbl_extend('keep', { channel = row.channel }, msg) or row
  else
    row = state.rows[vim.fn.line('.')]
    msg = row
  end
  if not row then return nil end
  return { list = list, ws = state.ws, row = row, msg = msg, reader = reader and buf or state.reader }
end

-- the reactions' chips of the reader buffer: each one's text on a background of its own (SlackReaction), yours
-- in SlackReactionMine, so they read as buttons; theirs have the user ids of who reacted, yours the workspace's
-- whoami (asked once, then painted again)
local chips_ns = vim.api.nvim_create_namespace('user.slack.chips')

local function paint_chips(buf)
  local reader = readers[buf]
  if not reader then return end
  vim.api.nvim_buf_clear_namespace(buf, chips_ns, 0, -1)
  local mine = me[reader.ws or '']
  local ask = false
  for _, c in ipairs(reader.chips) do
    local is_mine = mine and vim.tbl_contains(c[4] or {}, mine)
    ask = ask or (c[4] and not mine)
    vim.api.nvim_buf_set_extmark(buf, chips_ns, c[1], c[2], { end_col = c[3],
      hl_group = is_mine and 'SlackReactionMine' or 'SlackReaction', strict = false })
  end
  if ask then whoami(reader.ws, function() if readers[buf] == reader then paint_chips(buf) end end) end
end

-- thread_key(row), thread_fresh(cached, row): a thread's key in the messages cache (channel and the thread's ts),
-- and whether a cached copy is still the thread: when the row of the list says what it knew then, the number of
-- replies and the newest one's ts (a message without replies has neither). A row that is itself a reply (a
-- search hit) says nothing of its thread, so its cached copy is never taken as current, nor is one of a list that
-- may leave the counts out (thread_fresh); it is shown at once all the same, and asked for again.
local function thread_key(row) return 'thread:' .. row.channel .. ':' .. (row.thread_ts or row.ts) end

local function thread_fresh(cached, row, kind)
  if row.thread_ts and row.thread_ts ~= row.ts then return false end
  if type(cached) ~= 'table' or type(cached.msgs) ~= 'table' or #cached.msgs == 0 then return false end
  -- the counts are Slack's where the list is a channel or unread messages (a message without replies has none);
  -- other lists (a search, saved, threads) may leave them out, so there is nothing to compare
  local src = sources[kind]
  if row.replies == nil and not (kind == 'channel' or (src and src.unread)) then return false end
  return (cached.replies or 0) == (row.replies or 0) and cached.latest == row.latest_reply
end

-- save_thread(ws, row, msgs): the thread kept in the cache with what the row knew of it
local function save_thread(ws, row, msgs)
  cache.put('slack', ws, thread_key(row), { msgs = msgs, replies = row.replies or 0, latest = row.latest_reply })
  save_names(ws)
end

-- show(list, row, msgs[, keep]): the thread of the list's row, msgs, in the reader below the list, laid out as
-- Slack does: each message under a line with its sender's initials, name and time (only the time on the thread's
-- own day), its text indented under the name, then what it shares or previews as a quote behind a bar (with who
-- posted it, and where), its files and its reactions as chips (chips); a "2 replies ───" line, then the replies
-- indented behind a bar. The text is laid out here (user/slack/mrkdwn, user/messages/wrap), not by the window:
-- at most 80 columns of text, the indent and the quote's bar on every line, a list's or an emoji's marker hanging,
-- the markup drawn and links as their label (links: gx opens the one under the cursor). A day line shows where a
-- thread goes on another day. keep: the cursor stays where it was (the thread changed under it, or the window was
-- resized) instead of going to the top.
local function show(list, row, msgs, keep)
  local state = lists[list]
  if not (state and vim.api.nvim_buf_is_valid(list)) then return end
  local win_now = (state.reader and vim.api.nvim_buf_is_valid(state.reader) and vim.fn.win_findbuf(state.reader)[1])
      or vim.fn.win_findbuf(list)[1]
  local win_width = (win_now and vim.api.nvim_win_get_width(win_now) or vim.o.columns) - 2
  -- hls: { line, from, to, group } (0-based line, byte columns); links: { line, from, to, url }; bars: the reply
  -- lines (0-based) the bar goes on
  local lines, at, hls, links, bars = {}, {}, {}, {}, {}
  local function put(text, group)
    table.insert(lines, text)
    if group then table.insert(hls, { #lines - 1, 0, #text, group }) end
  end
  local function put_wrapped(wl)
    for _, l in ipairs(wl) do
      table.insert(lines, l.text)
      for _, m in ipairs(l.marks) do table.insert(hls, { #lines - 1, m[1], m[2], m[3] }) end
      for _, k in ipairs(l.links) do table.insert(links, { #lines - 1, k[1], k[2], k[3] }) end
    end
  end
  -- senders[line] = { column, name }, stamps[line] = the time of the message starting there, ranges[i] = the
  -- first and last line (1-based) of message i, chips = { line, from column, to column, users } (0-based line)
  local senders, stamps, ranges, chips = {}, {}, {}, {}
  local day = os.date('%Y-%m-%d', tonumber(msgs[1].ts) or 0)
  local bar = { { text = '┃ ', hls = { 'SlackQuoteBar' } } }
  for i, msg in ipairs(msgs) do
    local indent = i > 1 and '  ' or ''
    if i == 2 then
      put('  ' .. count(#msgs - 1, 'reply', 'replies') .. ' ' .. string.rep('─', 40), 'MessagesQuiet')
      put('')
    end
    local first = #lines
    local t = tonumber(msg.ts)
    local time = (i > 1 and t and os.date('%Y-%m-%d', t) == day) and os.date('%H:%M', t) or when(msg.ts, true)
    local name = sender(state.ws, msg)
    senders[#lines] = { #indent, name }
    stamps[#lines + 1] = t
    at[#lines + 1] = i
    put(indent .. name .. '   ' .. time)
    table.insert(hls, { #lines - 1, #indent + #name, #lines[#lines], 'SlackDate' })
    -- the text goes under the name, after the initials (3 columns)
    local body = indent .. '   '
    local width = math.min(win_width, wrap.width(body) + 80)
    local function lay(block, quoted)
      local lead = { { text = body } }
      if quoted then lead = { lead[1], bar[1] } end
      if block.kind == 'blank' then
        if quoted then put_wrapped(wrap.lines({}, width, lead)) else put('') end
      elseif block.kind == 'code' then
        put_wrapped(wrap.lines({ { text = block.text, hls = { 'SlackCode' } } }, math.huge, lead))
      else
        local hang = vim.list_extend({}, lead)
        table.insert(hang, { text = string.rep(' ', mrkdwn.hang(block.text)) })
        put_wrapped(wrap.lines(mrkdwn.spans(block.text), width, lead, hang))
      end
    end
    for k, part in ipairs(parts(state.ws, msg)) do
      if part.kind == 'file' then
        put(body .. part.text, 'MessagesQuiet')
      else
        if k > 1 then put('') end
        if part.head then
          put_wrapped(wrap.lines({ { text = part.head, hls = { 'MessagesQuiet' } } }, width, { { text = body }, bar[1] }))
        end
        for _, block in ipairs(mrkdwn.blocks(part.text)) do lay(block, part.kind == 'quote' or block.kind == 'quote') end
      end
    end
    if #(msg.reactions or {}) > 0 then
      put('')
      local line, col = body, #body
      for _, r in ipairs(msg.reactions) do
        local chip = ' ' .. emoji(':' .. r.name .. ':') .. ' ' .. (r.count or 1) .. ' '
        table.insert(chips, { #lines, col, col + #chip, r.users })
        line, col = line .. chip .. ' ', col + #chip + 1
      end
      put(line)
    end
    ranges[i] = { first + 1, #lines }
    if i > 1 then for l = first, #lines - 1 do table.insert(bars, l) end end
    put('')
  end

  local reader = state.reader
  local kept = keep and reader and vim.api.nvim_buf_is_valid(reader) and vim.fn.win_findbuf(reader)[1]
  kept = kept and vim.api.nvim_win_get_cursor(kept)
  if not (reader and vim.api.nvim_buf_is_valid(reader)) then
    reader = vim.api.nvim_create_buf(false, true)
    state.reader = reader
    vim.bo[reader].bufhidden = 'hide'
    vim.api.nvim_create_autocmd('BufWipeout', { buffer = reader, callback = function() readers[reader] = nil end })
    require('user.slack.keymaps').read_keys(reader)
  end
  readers[reader] = { list = list, row = row, msgs = msgs, at = at, ws = state.ws, chips = chips, links = links }
  pcall(vim.api.nvim_buf_set_name, reader, 'slack://' .. state.ws .. '/' .. row.channel .. '/' .. row.ts)
  vim.bo[reader].readonly, vim.bo[reader].modifiable = false, true
  vim.api.nvim_buf_set_lines(reader, 0, -1, false, lines)
  -- the filetype for lualine and the ftplugin; the highlighting is this function's, so markdown's is stopped
  if vim.bo[reader].filetype ~= 'markdown.slack' then
    vim.bo[reader].filetype = 'markdown.slack'
    -- markdown's ftplugin binds ]] and [[ (sections) for the buffer: the reader's keys go on after it
    require('user.slack.keymaps').read_keys(reader)
  end
  pcall(vim.treesitter.stop, reader)
  vim.bo[reader].syntax = 'OFF'
  vim.bo[reader].modifiable, vim.bo[reader].modified, vim.bo[reader].readonly = false, false, true
  vim.api.nvim_buf_clear_namespace(reader, ns, 0, -1)
  for _, m in ipairs(hls) do
    vim.api.nvim_buf_set_extmark(reader, ns, m[1], m[2], { end_col = m[3], hl_group = m[4], strict = false })
  end
  for l, s in pairs(senders) do look.avatar(reader, ns, l, s[1], s[2], s[1] + #s[2]) end
  look.days(reader, ns, stamps, { spans = true })
  paint_chips(reader)
  for _, l in ipairs(bars) do
    vim.api.nvim_buf_set_extmark(reader, ns, l, 0, { virt_text = { { '▎', 'SlackThread' } }, virt_text_pos = 'overlay' })
  end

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
  vim.wo[win].wrap, vim.wo[win].linebreak, vim.wo[win].breakindent = true, true, true
  vim.wo[win].conceallevel, vim.wo[win].fillchars = 0, 'eob: '
  if kept then
    vim.api.nvim_win_set_cursor(win, { math.min(kept[1], #lines), kept[2] })
  else
    vim.api.nvim_win_set_cursor(win, { 1, 0 })
  end
  -- the message under the cursor: the last one that starts on or above its line (the first above them all)
  local function span(line)
    local at_line = 1
    for i, r in ipairs(ranges) do if r[1] <= line then at_line = i end end
    return ranges[at_line][1], ranges[at_line][2]
  end
  local index = 0
  for i, r in ipairs(state.rows) do if row_id(r) == row_id(row) then index = i end end
  look.window(win, 'reader', { key = 'slack:' .. state.ws, title = function() return list_title(state) end,
    busy = function() return state.loading end, span = span })
  vim.wo[win].winbar = ' ' .. conv(state.ws, row):gsub('%%', '%%%%') ..
      (#msgs > 1 and ('  ·  thread, ' .. count(#msgs - 1, 'reply', 'replies')) or '') ..
      '%=' .. (index > 0 and (index .. ' of ' .. #state.rows .. ' ') or '')
  look.paint(list)
end

-- a draft from the inbox agent shows its ✉ in the open Later lists at once (user/messages/tasks)
tasks.on_draft(function()
  for buf, state in pairs(lists) do
    if vim.api.nvim_buf_is_valid(buf) and state.rows and state.kind == 'saved' then render(buf) end
  end
end)

-- in_later(ctx[, or_waiting]): whether the action is in Later (the todo view) or its reader (or_waiting: or in
-- the waiting list, whose p and P draft a nudge); says where to go when not
local function in_later(ctx, or_waiting)
  local kind = lists[ctx.list].kind
  if kind == 'saved' or (or_waiting and kind == 'waiting') then return true end
  vim.notify('That works on a task: s it, then use the todo view (slack todo)', vim.log.levels.INFO)
end

-- note(): ,n in Later or its reader: your own note on the saved task, what to do and how, in a window of its
-- own (user/codetour/editor), kept with the title triage gave it (user/messages/tasks) and shown at the end of
-- its row; saved empty, it goes. e completing the task drops it.
function M.note()
  local ctx = context()
  if not ctx or not in_later(ctx) then return end
  local row = ctx.row
  local key = tasks.key_saved(ctx.ws, row.channel, row.ts)
  local task = tasks.get(key)
  require('user.codetour.editor').edit({ text = task and task.note or '', title = 'note · ' .. conv(ctx.ws, row),
    at_cursor = true, on_save = function(text)
      tasks.set_note(key, text, about(ctx.ws, row))
      if vim.api.nvim_buf_is_valid(ctx.list) then render(ctx.list) end
    end })
end

-- plain(ws, msg): what a message says as plain text for the inbox agent: readable's mentions as @name, links as
-- [label](url), attachments quoted under it, files named
local function plain(ws, msg)
  local L, N = mrkdwn.LINK, mrkdwn.MENTION
  local out = {}
  for _, part in ipairs(parts(ws, msg)) do
    local text = part.text:gsub(L.open .. '([^' .. L.mid .. ']*)' .. L.mid .. '([^' .. L.close .. ']*)' .. L.close,
      function(label, url) return label == url and url or ('[' .. label .. '](' .. url .. ')') end)
      :gsub('[' .. N.open .. N.close .. ']', '')
    if part.kind == 'quote' then
      text = (part.head and ('> ' .. part.head .. ':\n') or '') .. text:gsub('[^\n]+', '> %0')
    end
    table.insert(out, text)
  end
  return table.concat(out, '\n')
end

-- alert_slack(ws, data): what an unread answer says of the alerts (user/messages/alerts). Any nvim settles them: an
-- alerted message is read once its conversation is no longer unread or its read cursor is past it (a thread's,
-- once no followed thread mentions you). The watching nvim (user/messages/watch) also offers the answer's
-- messages that need you: from a person (not you, not a bot), in a DM or a group DM, or naming you (<@you>, not
-- @here or @channel), the unread thread replies too. Not one the focused reader shows.
alert_slack = function(ws, data)
  local alerts = require('user.messages.alerts')
  local s = summary[ws] or { convs = {} }
  alerts.settle('slack:' .. ws, function(it)
    local o = it.open or {}
    if o.thread_ts then
      if data.threads and (data.threads.mention_count or 0) == 0 then return false end
      return nil
    end
    local c = s.convs[o.channel]
    if not c then return false end
    if c.last_read and (tonumber(c.last_read) or 0) >= (tonumber(o.ts) or 0) then return false end
  end)
  if not require('user.messages.watch').holding() then return end
  local any = type((data.threads or {}).items) == 'table' and #data.threads.items > 0
  for _, c in ipairs(data.unread_channels or {}) do any = any or c.messages ~= nil end
  if not any then return end
  whoami(ws, function(uid)
    local items = {}
    local function consider(channel, where, dm, msg, thread_ts)
      if not msg.user or msg.user == uid or msg.bot_id or msg.subtype == 'bot_message' then return end
      local named = tostring(msg.text or ''):find('<@' .. uid .. '[>|]') ~= nil
      if not (dm or named) then return end
      table.insert(items, { id = 'slack:' .. ws .. ':' .. channel .. ':' .. msg.ts, kind = dm and 'dm' or 'mention',
        at = tonumber(msg.ts), who = look.short(who(ws, msg.user, msg.username)), where = not dm and where or nil,
        text = plain(ws, msg):match('[^\n]+') or '', open = { tool = 'slack', ws = ws, channel = channel, ts = msg.ts,
          thread_ts = thread_ts } })
    end
    for _, c in ipairs(data.unread_channels or {}) do
      for _, msg in ipairs(c.messages or {}) do consider(c.id, conversation_name(ws, c), is_dm(c), msg) end
    end
    for _, t in ipairs((data.threads or {}).items or {}) do
      local replies = type(t.unread_replies) == 'table' and t.unread_replies or type(t.replies) == 'table' and t.replies or {}
      for _, msg in ipairs(replies) do
        consider(t.channel_id, channel_name(ws, t.channel_id), (t.channel_id or ''):match('^D') ~= nil, msg, t.thread_ts)
      end
    end
    alerts.offer('slack:' .. ws, items, function(it)
      local r = readers[vim.api.nvim_get_current_buf()]
      if not (r and r.row and r.row.channel == it.open.channel) then return false end
      for _, m in ipairs(r.msgs or {}) do
        if m.ts == it.open.ts then return true end
      end
      return false
    end)
  end)
end

-- scanned[ws]: what the last alerts_scan saw of the conversations that need you, so it reads their messages
-- only when that changed
local scanned = {}

-- alerts_scan(done): the watching nvim's look for alerts every 5 minutes (user/messages/watch): each workspace's
-- unread conversations without the messages (one cheap call, absorbed); when the DMs or the mentions of you
-- changed since the last look, their unread messages (DMs and group DMs in one call, the conversations that
-- mention you in another), which absorb offers as alerts. Then done(); nothing said, failed or not.
function M.alerts_scan(done)
  if vim.fn.executable('slackcli') == 0 then return done() end
  M.workspaces(function(found)
    local left = #found
    local function one()
      left = left - 1
      if left == 0 then done() end
    end
    local quiet = { quiet = true, silent = true }
    for _, ws in ipairs(found) do
      run(ws, { 'conversations', 'unread', '--fields', 'id,name,user,mention_count,has_unreads,unread_count,is_im,is_mpim' },
        function(data)
          absorb(ws, data)
          local dms, named, sig = 0, 0, {}
          for _, c in ipairs(data.unread_channels or {}) do
            if is_dm(c) then
              dms = dms + 1
              table.insert(sig, c.id .. ':' .. (c.unread_count or c.mention_count or 1))
            elseif (c.mention_count or 0) > 0 then
              named = named + 1
              table.insert(sig, c.id .. ':' .. c.mention_count)
            end
          end
          table.sort(sig)
          local key = table.concat(sig, ' ') .. ' threads:' .. ((data.threads or {}).mention_count or 0)
          if key == scanned[ws] then return one() end
          scanned[ws] = key
          local calls = {}
          if dms > 0 then
            table.insert(calls, { 'conversations', 'unread', '--messages', '--types', 'dms,groups', '--max-conversations',
              tostring(math.min(dms, 10)), '--limit', '10' })
          end
          if named > 0 or ((data.threads or {}).mention_count or 0) > 0 then
            table.insert(calls, { 'conversations', 'unread', '--messages', '--max-conversations',
              tostring(math.min(math.max(named, 1), 10)), '--limit', '10' })
          end
          local function nxt(i)
            local args = calls[i]
            if not args then return one() end
            run(ws, args, function(d)
              absorb(ws, d, vim.tbl_contains(args, '--types'))
              nxt(i + 1)
            end, vim.tbl_extend('force', quiet, { on_fail = function() nxt(i + 1) end }))
          end
          nxt(1)
        end, vim.tbl_extend('force', quiet, { on_fail = one }))
    end
  end, true, done)
end

-- open_message(o): an alert's click (user/messages/alerts, open): the message in its channel or DM, the cursor on
-- it (a reply: on its thread) and its thread in the reader, as gc shows one
function M.open_message(o)
  M.open(o.ws, 'channel', { id = o.channel, name = channel_name(o.ws, o.channel) }, nil, o.channel .. '/' .. (o.thread_ts or o.ts))
end

-- hand_over(rows): the rows' tasks, each with its thread read from Slack, to the inbox agent
-- (user/messages/tasks), which drafts an answer for r to start from; nothing is sent
local function hand_over(list, rows)
  local state = lists[list]
  local read, left = {}, #rows
  local function one_done()
    left = left - 1
    if left > 0 then return end
    local items = {}
    for i = 1, #rows do if read[i] then table.insert(items, read[i]) end end
    if #items > 0 and tasks.hand_over(items) then
      vim.notify(#items .. (#items == 1 and ' task' or ' tasks') .. ' handed to the inbox agent', vim.log.levels.INFO)
    end
  end
  for i, row in ipairs(rows) do
    run(state.ws, { 'conversations', 'read', row.channel, '--thread-ts', row.thread_ts or row.ts, '--limit', '50' },
      function(data)
        local msgs = data.messages or {}
        if #msgs == 0 then msgs = { row } end
        local lines = {}
        for _, m in ipairs(msgs) do
          table.insert(lines, string.format('[%s] %s%s: %s', when(m.ts, true), m.ts == row.ts and '(the task) ' or '',
            who(state.ws, m.user, m.username), plain(state.ws, m)))
        end
        read[i] = { key = tasks.key_saved(state.ws, row.channel, row.ts),
          source = 'slack, workspace ' .. label(state.ws) .. ', ' .. conv(state.ws, row),
          from = who(state.ws, row.user, row.username), subject = '(a Slack message; its thread below)',
          when = when(row.ts, true), text = table.concat(lines, '\n'),
          ask = state.kind == 'waiting' and waiting.nudge or nil }
        one_done()
      end, { on_fail = one_done, quiet = i > 1 })
  end
end

-- hand_over(): p in Later or its reader: the cursor's task (or the selection's, hand_over_selection) to the
-- inbox agent; in the waiting list, to draft a nudge
function M.hand_over()
  local ctx = context()
  if ctx and in_later(ctx, true) then hand_over(ctx.list, { ctx.row }) end
end

-- follow_up(): P in Later or its reader: tell the inbox agent something about this task, "About <task>: "
-- pasted into its prompt for you to finish; a task it doesn't have yet is handed over as p does
-- (user/messages/tasks)
function M.follow_up()
  local ctx = context()
  if not ctx or not in_later(ctx, true) then return end
  local row = ctx.row
  tasks.follow_up(tasks.key_saved(ctx.ws, row.channel, row.ts), about(ctx.ws, row),
    function() hand_over(ctx.list, { row }) end)
end

function M.hand_over_selection()
  local list = vim.api.nvim_get_current_buf()
  local state = lists[list]
  if not state then return end
  local a, b = vim.fn.line('v'), vim.fn.line('.')
  if a > b then a, b = b, a end
  vim.cmd('normal! \27')
  if not in_later({ list = list }, true) then return end
  local rows = {}
  for l = a, b do if state.rows[l] then table.insert(rows, state.rows[l]) end end
  hand_over(list, rows)
end

-- in_channel(): gc, the message on the cursor (in the reader: the one it shows) in its own channel or DM, the
-- cursor on it (a reply: on its thread's first message) and its thread in the reader, so what was said around it
-- is there to read; Ctrl-o comes back to the list it came from. For Later's tasks, whose e completes them there.
function M.in_channel()
  local ctx = context()
  if not ctx then return end
  local row, state = ctx.row, lists[ctx.list]
  local name = channel_name(state.ws, row.channel)
  if name == row.channel then name = conv(state.ws, row) end
  for _, w in ipairs(vim.fn.win_findbuf(ctx.list)) do vim.api.nvim_set_current_win(w) break end
  M.open(state.ws, 'channel', { id = row.channel, name = name }, nil, row.channel .. '/' .. (row.thread_ts or row.ts))
end

-- read([row, list, force, keep]): the thread of the row on the cursor's line (or row of list) in the reader (show).
-- Its cached copy is shown at once, and when the row says nothing newer came (thread_fresh) that is all; else,
-- or with force (R, and after sending), slackcli is asked and its answer replaces it, keep leaving the cursor
-- where it was. One read at a time counts: an answer that arrives after another thread was asked for is dropped.
-- Nothing is marked read (e does that).
function M.read(row, list, force, keep)
  if not list then
    local ctx = context()
    if not ctx then return end
    row, list = row or ctx.row, ctx.list
  end
  local state = lists[list]
  if not state then return end
  state.reading = (state.reading or 0) + 1
  local mine = state.reading
  local saved = cache.get('slack', state.ws, thread_key(row))
  local have = type(saved) == 'table' and type(saved.msgs) == 'table' and #saved.msgs > 0
  if have and not force then
    load_names(state.ws)
    show(list, row, saved.msgs, keep)
    if thread_fresh(saved, row, state.kind) then return end
  end
  run(state.ws, { 'conversations', 'read', row.channel, '--thread-ts', row.thread_ts or row.ts, '--limit', '200' },
    function(data)
      if lists[list] ~= state or state.reading ~= mine or not vim.api.nvim_buf_is_valid(list) then return end
      local msgs = data.messages or {}
      if #msgs == 0 then msgs = { row } end
      save_thread(state.ws, row, msgs)
      show(list, row, msgs, keep or (have and not force))
    end)
end

-- step(delta): the next (1) or previous (-1) row of the list in the reader; from a row e took out of the list
-- (state.stayed), the row that followed it or the one before that
function M.step(delta)
  local ctx = context()
  if not ctx then return end
  local state = lists[ctx.list]
  local rows = state.rows
  local here, to = row_id(ctx.row), nil
  for i, row in ipairs(rows) do
    if row_id(row) == here then to = i + delta end
  end
  -- the row e or s took out of the list while the reader stayed on it: on from where it was
  if not to and state.stayed and state.stayed.id == here then
    local follows = #rows + 1
    for i, row in ipairs(rows) do
      if row_id(row) == state.stayed.next then follows = i end
    end
    to = delta > 0 and follows or follows - 1
  end
  if not (to and rows[to]) then return end
  for _, w in ipairs(vim.fn.win_findbuf(ctx.list)) do vim.api.nvim_win_set_cursor(w, { to, 0 }) end
  return M.read(rows[to], ctx.list)
end

-- after(ctx, drop[, stay]): what follows an action on a row: the rows drop(row) is true for leave the list
-- (without asking slackcli again, which for what's unread is one call per conversation), and when the action
-- was on the row the reader shows, the reader goes on to the next row left; without one, it closes. With stay
-- (e, s), the reader keeps showing what it shows and nothing moves: state.stayed = { id, next } says which row
-- followed the one that left, for ]] and [[ (step). Actions are done
-- on screen first and sent to Slack after (docs/slack.md, "To look out for"), so it returns undo(), which
-- puts the rows back (and the reader on its row) when slackcli refuses, and settle(), to call when slackcli
-- answered. Until then the rows are in state.acting, which a reload keeps out of its answer. Rows are told
-- apart by row_id, as a reload made new ones; undo puts the old rows back only if no reload replaced them
-- meanwhile, else it asks again.
local function after(ctx, drop, stay)
  local state = lists[ctx.list]
  local shown = ctx.reader and readers[ctx.reader]
  local here = row_id(ctx.row)
  local on_shown = shown and row_id(shown.row) == here
  local next_row
  for i, row in ipairs(state.rows) do
    if row_id(row) == here then
      for j = i + 1, #state.rows do
        if not (drop and drop(state.rows[j])) then next_row = state.rows[j] break end
      end
    end
  end
  -- what leaves goes from all (the answer) and from rows (what is shown) alike; drop only ever names rows of
  -- the conversation acted on, which the filters show or hide as one
  -- the answer kept for the next time the list opens (results) is of every kind: when all is one kind's (a
  -- kind filter asked Slack for it, state.types), what leaves goes from the kept one's own rows
  local before, kept, ids = state.all, nil, {}
  local key = result_key(state)
  local had = key and results[key] and state.types and results[key].rows or nil
  if drop then
    for _, r in ipairs(state.all) do
      if drop(r) then
        local id = row_id(r)
        table.insert(ids, id)
        state.dropped[id], state.acting[id] = true, true
      end
    end
    kept = vim.tbl_filter(function(r) return not drop(r) end, state.all)
    state.all = kept
    state.rows = vim.tbl_filter(function(r) return not drop(r) end, state.rows)
    if key and results[key] then
      remember(state, had and vim.tbl_filter(function(r) return not drop(r) end, had) or kept, results[key].more)
    end
  end
  local function settle()
    for _, id in ipairs(ids) do state.acting[id] = nil end
  end
  local function undo()
    settle()
    if lists[ctx.list] ~= state then return end
    for _, id in ipairs(ids) do state.dropped[id] = nil end
    -- back into the answer, then shown as the filters on now say (they may have changed since)
    if drop and state.all == kept then
      state.all = before
      narrow(ctx.list)
      if key and results[key] then remember(state, had or before, results[key].more) end
    elseif drop then
      reload_soon(ctx.list)
    end
    render(ctx.list)
    if on_shown then M.read(ctx.row, ctx.list) end
  end
  render(ctx.list)
  if not on_shown then return undo, settle end
  if stay then
    if drop then state.stayed = { id = here, next = next_row and row_id(next_row) } end
    return undo, settle
  end
  if not next_row then
    if drop then close_reader(ctx.list) end
    return undo, settle
  end
  for i, row in ipairs(state.rows) do
    if row == next_row then
      for _, w in ipairs(vim.fn.win_findbuf(ctx.list)) do vim.api.nvim_win_set_cursor(w, { i, 0 }) end
    end
  end
  M.read(next_row, ctx.list)
  return undo, settle
end

-- undos: what u takes back, the newest last, at most 10 (per nvim): each step { ws, channel, cname, prev,
-- saved, completed, rows, summary, channel_list }. prev is the read cursor Slack had before (mark-read's previous_last_read; false
-- when the step moved none), saved the { channel, ts } s put in Later, completed the one e completed in Later,
-- waiting the key of a waiting list's row e dropped (user/messages/waiting),
-- rows the undo after() gave, which puts the list's rows back, summary the one forget() gave, and
-- channel_list the channel's list buffer e was pressed in, whose new line goes back to prev.
local undos = {}

-- remember_undo(step): a step for u, once Slack took it
local function remember_undo(step)
  table.insert(undos, step)
  if #undos > 10 then table.remove(undos, 1) end
end

-- undo(): u, the last e, s or U taken back: the read cursor goes back to where Slack had it, what s saved
-- leaves Later (what e completed there is reopened), and the rows come back to the list (or it is asked again
-- when a reload replaced them). The message line says what came back.
function M.undo()
  local step = table.remove(undos)
  if not step then return vim.notify('Nothing to undo', vim.log.levels.INFO) end
  if step.requeue then
    -- a cancelled Later message goes back in nvim's queue (user/slack/later), and its row back in the list
    later_mod.add(step.requeue)
    if step.rows then step.rows() end
    vim.notify('↶ The message for ' .. step.cname .. ' is queued again', vim.log.levels.INFO)
    return
  end
  local left = 0
  local function one_done()
    left = left - 1
    if left > 0 then return end
    if step.waiting then
      waiting.restore(step.waiting)
      sidebar.refresh()
    end
    if step.rows then step.rows() end
    if step.summary then step.summary() end
    -- a channel's list draws its new line where the read cursor is again
    local st = step.channel_list and lists[step.channel_list]
    if st and step.prev then
      st.last_read = step.prev
      render(step.channel_list)
    end
    local what = step.waiting and ('Waiting on ' .. step.cname .. ' again') or
        step.prev and (step.cname .. ' unread again after ' .. when(step.prev, true)) or
        step.completed and 'The task is back in Later' or step.cname .. ' as it was'
    vim.notify('↶ ' .. what .. (step.saved and ', and out of Later' or ''), vim.log.levels.INFO)
  end
  local calls = {}
  if step.prev then
    table.insert(calls, { 'conversations', 'mark-read', step.channel, '--ts', step.prev, '--yes' })
  end
  if step.saved then
    table.insert(calls, { 'saved', 'remove', '--channel-id', step.saved.channel, '--timestamp', step.saved.ts, '--yes' })
  end
  if step.completed then
    table.insert(calls, { 'saved', 'reopen', '--channel-id', step.completed.channel, '--timestamp', step.completed.ts })
  end
  if #calls == 0 then
    left = 1
    return one_done()
  end
  left = #calls
  for _, args in ipairs(calls) do
    -- a step Slack refused goes back on the stack, so u can try again
    run(step.ws, args, one_done, { on_fail = function() remember_undo(step) end })
  end
end

-- done([ctx]): e, the message dealt with (ctx: the one s saved, else the cursor's), on screen at once and then
-- sent to Slack; if slackcli fails, it comes back (after) and slackcli's error is shown. In what's unread (and
-- the unread DMs), the whole conversation is: Slack keeps one read cursor per channel, so marking one message
-- marks every older one too, and in a newest-first list those are below it, unseen; so the cursor goes to the
-- conversation's newest message and all its rows leave the list. In a channel, it's marked read up to this
-- message; in the saved items, it's completed. The reader keeps showing what it shows and the cursor stays (]]
-- goes on), after s too. A search's results have no read state: e says so (s there only saves). Thread
-- replies keep their own read state in Slack, which slackcli can't change: e marks the channel.
function M.done(ctx)
  ctx = ctx or context()
  if not ctx then return end
  local state = lists[ctx.list]
  local row = ctx.row
  if state.kind == 'waiting' then
    -- dropped from the waiting list for good (user/messages/waiting), nothing asked of Slack
    waiting.dismiss(row.waiting, about(ctx.ws, row))
    local undo, settle = after(ctx, function(r) return r.waiting == row.waiting end, true)
    settle()
    remember_undo({ ws = ctx.ws, cname = conv(ctx.ws, row), rows = undo, waiting = row.waiting })
    sidebar.refresh()
    return vim.notify('✓ No longer waiting on ' .. conv(ctx.ws, row) .. '  ·  u undoes', vim.log.levels.INFO)
  end
  if not ctx.saving then triage.handled(triage.key_slack(ctx.ws, row.channel), 'read', about(ctx.ws, row)) end
  local here = row_id(row)
  if state.kind == 'saved' then
    tasks.finished(tasks.key_saved(ctx.ws, row.channel, row.ts))
    local undo, settle = after(ctx, function(r) return row_id(r) == here end, true)
    return run(ctx.ws, { 'saved', 'complete', '--channel-id', row.channel, '--timestamp', row.ts }, function()
      settle()
      remember_undo({ ws = ctx.ws, cname = conv(ctx.ws, row), completed = { channel = row.channel, ts = row.ts },
        rows = undo })
      vim.notify('✓ Completed  ·  u undoes', vim.log.levels.INFO)
    end, { on_fail = undo })
  end
  if state.kind == 'search' then
    return vim.notify(ctx.saved and 'Saved for later' or 'A search result: nothing to mark read here', vim.log.levels.INFO)
  end
  if state.kind == 'threads' then
    local undo, settle = after(ctx, function(r) return row_id(r) == here end, true)
    remember_undo({ ws = ctx.ws, cname = conv(ctx.ws, row), rows = undo })
    return settle() -- nothing is asked of Slack, so nothing is in flight
  end
  local ts = row.ts
  local inbox = sources[state.kind] and sources[state.kind].unread
  if inbox then
    for _, r in ipairs(state.all) do
      if r.channel == row.channel and tonumber(r.ts) > tonumber(ts) then ts = r.ts end
    end
  end
  local restore = inbox and forget(ctx.ws, row.channel) or function() end
  local undo, settle = after(ctx, inbox and function(r) return r.channel == row.channel end or nil, true)
  run(ctx.ws, { 'conversations', 'mark-read', row.channel, '--ts', ts, '--yes' }, function(data)
    settle()
    if not inbox then forget(ctx.ws, row.channel) end
    if state.kind == 'channel' and lists[ctx.list] == state then
      state.last_read = ts
      render(ctx.list)
    end
    local cname = conv(ctx.ws, row)
    remember_undo({ ws = ctx.ws, channel = row.channel, cname = cname, prev = data.previous_last_read or false,
      saved = ctx.saved, rows = undo, summary = inbox and restore or nil,
      channel_list = state.kind == 'channel' and ctx.list or nil })
    vim.notify('✓ ' .. cname .. ' marked read' .. (ctx.saved and ', saved for later' or '') .. '  ·  u undoes',
      vim.log.levels.INFO)
  end, { on_fail = function()
    restore()
    undo()
  end })
end

-- unread(): U, the channel marked unread from this message on (its read cursor set just before it)
function M.unread()
  local ctx = context()
  if not ctx then return end
  if lists[ctx.list].kind == 'waiting' then return vim.notify(waiting.hint, vim.log.levels.INFO) end
  run(ctx.ws, { 'conversations', 'mark-read', ctx.row.channel, '--ts', unread_from(ctx.row.ts), '--yes' }, function(data)
    local cname = conv(ctx.ws, ctx.row)
    vim.notify('Unread from ' .. when(ctx.row.ts, true) .. ' in ' .. cname .. '  ·  u undoes', vim.log.levels.INFO)
    remember_undo({ ws = ctx.ws, channel = ctx.row.channel, cname = cname, prev = data.previous_last_read or false })
    after(ctx)
  end)
end

-- save(): s, the message (in a reader: the one on the cursor's line) added to Later as a to-do and then marked
-- read as e marks it (done(ctx): in what's unread the whole conversation), since a task is handled: it lives in
-- Later, not among the unread, with triage's title when it suggested the task (user/messages/triage). In Later itself it's only saved again. Nothing moves after it, as after e.
function M.save(ctx)
  ctx = ctx or context()
  if not ctx then return end
  if lists[ctx.list].kind == 'waiting' then return vim.notify(waiting.hint, vim.log.levels.INFO) end
  -- in a triage list, the message triage named as the task, when it named one in this conversation
  local key = triage.key_slack(ctx.ws, ctx.row.channel)
  local sug = triage.get(key)
  local ts = ctx.msg.ts
  if sug and sug.message and sug.message ~= '' and lists[ctx.list].kind == 'triage' and not readers[vim.api.nvim_get_current_buf()] then
    ts = sug.message
  end
  triage.handled(key, 'task', about(ctx.ws, ctx.row), tasks.key_saved(ctx.ws, ctx.msg.channel, ts))
  ctx.saving = true
  run(ctx.ws, { 'saved', 'add', '--channel-id', ctx.msg.channel, '--timestamp', ts }, function()
    ctx.saved = { channel = ctx.msg.channel, ts = ts }
    if lists[ctx.list] and lists[ctx.list].kind ~= 'saved' then return M.done(ctx) end
    vim.notify('Saved for later', vim.log.levels.INFO)
  end)
end

-- each_conversation(fn): fn(ctx) once for each conversation among the rows of the visual selection in a list
-- (e and s on a selection: Slack marks a whole conversation read, so one call each)
local function each_conversation(fn)
  local list = vim.api.nvim_get_current_buf()
  local state = lists[list]
  if not state then return end
  local a, b = vim.fn.line('v'), vim.fn.line('.')
  if a > b then a, b = b, a end
  vim.cmd('normal! \27')
  local seen, todo = {}, {}
  for l = a, b do
    local row = state.rows[l]
    if row and not seen[row.channel] then
      seen[row.channel] = true
      table.insert(todo, { list = list, ws = state.ws, row = row, msg = row, reader = state.reader })
    end
  end
  for _, ctx in ipairs(todo) do fn(ctx) end
end

function M.done_selection() each_conversation(M.done) end
function M.save_selection() each_conversation(M.save) end

-- frequent: the reactions at the top of +'s picker, in this order; the rest follow by name
local frequent = { 'eyes', '+1', 'white_check_mark', 'pray', 'tada', 'raised_hands', 'heart', 'joy', '100', 'rocket' }

-- own_emoji[ws]: the workspace's own emoji names (slackcli emoji list), asked once per nvim for +'s picker
local own_emoji = {}

-- pick_emoji(ws, on_pick): Slack's emoji and the workspace's own in a picker, as "👀  :eyes:", the frequent ones
-- first; Enter calls on_pick(name). A name typed that matches nothing is taken as it is (an emoji added since).
local function pick_emoji(ws, on_pick)
  local function show()
    emoji_names = emoji_names or require('user.slack.emoji')
    local entries, seen = {}, {}
    local function add(name, shown)
      if seen[name] then return end
      seen[name] = true
      table.insert(entries, string.format('%s\t%s  :%s:', name, shown, name))
    end
    for _, name in ipairs(frequent) do add(name, emoji_names[name]) end
    local rest = vim.tbl_keys(emoji_names)
    table.sort(rest)
    for _, name in ipairs(rest) do
      if not name:match('^skin%-tone') then add(name, emoji_names[name]) end
    end
    for _, name in ipairs(own_emoji[ws or ''] or {}) do add(name, '··') end
    require('fzf-lua').fzf_exec(entries, require('user.fzf-lua.config').picker('react', {
      fzf_opts = { ['--no-multi'] = true, ['--delimiter'] = '\t', ['--with-nth'] = '2..' },
      actions = {
        enter = function(selected, opts)
          local name = selected[1] and selected[1]:match('^([^\t]+)\t') or opts.last_query
          name = name and vim.trim(name):gsub('^:', ''):gsub(':$', '')
          if name and name ~= '' then on_pick(name) end
        end,
      },
    }))
  end
  if own_emoji[ws or ''] then return show() end
  run(ws, { 'emoji', 'list', '--fields', 'name' }, function(data)
    own_emoji[ws or ''] = vim.tbl_map(function(e) return e.name end, data.emoji or {})
    show()
  end, { quiet = true, on_fail = show })
end

-- find_msg(ctx): the message ctx.msg is in the reader's thread, and the reader's state; nil when no reader shows it
local function find_msg(ctx)
  local reader = ctx.reader and readers[ctx.reader]
  for _, m in ipairs(reader and reader.msgs or {}) do
    if m.ts == ctx.msg.ts then return m, reader end
  end
end

-- redraw(reader_buf, msgs): the reader again from its messages, where the cursor was, unless it shows another
-- thread by now
local function redraw(reader_buf, msgs)
  local reader = readers[reader_buf]
  if reader and reader.msgs == msgs then show(reader.list, reader.row, msgs, true) end
end

-- change_reaction(ctx, name, uid, add): your reaction :name: added (or taken away) on the message in the reader,
-- at once, before Slack is asked; returns undo(), which puts it back as it was, and persist(), which keeps the
-- thread in the cache once Slack took the change: the thread the change was made on (the reader's then, not
-- the one it shows by the time Slack answers) or, with no reader showing the message, forgets that thread's
-- cached copy, which is now out of date.
local function change_reaction(ctx, name, uid, add)
  local m, reader = find_msg(ctx)
  if not m then
    return function() end, function() cache.remove('slack', ctx.ws, thread_key(ctx.row)) end
  end
  local row, msgs, buf = reader.row, reader.msgs, ctx.reader
  local old = vim.deepcopy(m.reactions)
  local reactions = m.reactions or {}
  local at
  for i, r in ipairs(reactions) do if r.name == name then at = i end end
  if add then
    if not at then
      table.insert(reactions, { name = name, count = 1, users = { uid } })
    elseif not vim.tbl_contains(reactions[at].users or {}, uid) then
      reactions[at].users = reactions[at].users or {}
      table.insert(reactions[at].users, uid)
      reactions[at].count = (reactions[at].count or 0) + 1
    end
  elseif at then
    local r = reactions[at]
    r.users = vim.tbl_filter(function(u) return u ~= uid end, r.users or {})
    r.count = (r.count or 1) - 1
    if r.count <= 0 then table.remove(reactions, at) end
  end
  m.reactions = reactions
  redraw(buf, msgs)
  return function()
    m.reactions = old
    redraw(buf, msgs)
  end, function()
    -- the reader may show the thread again by now (asked for anew): its copy is newer than this one
    local now = readers[buf]
    if now and now.msgs ~= msgs and thread_key(now.row) == thread_key(row) then
      cache.remove('slack', ctx.ws, thread_key(row))
    else
      save_thread(ctx.ws, row, msgs)
    end
  end
end

-- unreact(): -, one of your reactions taken off the message: Slack is asked for the message's reactions (the
-- reader's may be old), the only one of yours is taken, or you pick it when there are more, and it goes from the
-- screen at once, then in Slack (and comes back, with slackcli's error, when it refuses)
function M.unreact()
  local ctx = context()
  if not ctx then return end
  local msg = ctx.msg
  local function remove(name, uid)
    local undo, persist = change_reaction(ctx, name, uid, false)
    run(ctx.ws, { 'messages', 'unreact', '--channel-id', msg.channel, '--timestamp', msg.ts, '--emoji', name },
      function()
        vim.notify('Took :' .. name .. ': away', vim.log.levels.INFO)
        persist()
      end, { on_fail = undo })
  end
  local function offer(reactions, uid)
    local mine = vim.tbl_filter(function(r) return vim.tbl_contains(r.users or {}, uid) end, reactions or {})
    if #mine == 0 then return vim.notify('No reaction of yours on this message', vim.log.levels.INFO) end
    if #mine == 1 then return remove(mine[1].name, uid) end
    emoji_names = emoji_names or require('user.slack.emoji')
    local entries = vim.tbl_map(function(r)
      return string.format('%s\t%s  :%s:', r.name, emoji_names[r.name] or '··', r.name)
    end, mine)
    require('fzf-lua').fzf_exec(entries, require('user.fzf-lua.config').picker('unreact', {
      fzf_opts = { ['--no-multi'] = true, ['--delimiter'] = '\t', ['--with-nth'] = '2..' },
      actions = {
        enter = function(selected)
          local name = selected[1] and selected[1]:match('^([^\t]+)\t')
          if name then remove(name, uid) end
        end,
      },
    }))
  end
  whoami(ctx.ws, function(uid)
    run(ctx.ws, { 'conversations', 'get', msg.channel, msg.ts, '--fields', 'reactions' }, function(data)
      offer(data.message and data.message.reactions, uid)
    end, { quiet = true })
  end)
end

-- react(): +, an emoji reaction to the message, picked by name (pick_emoji); shown as a chip at once, sent to
-- Slack after, and taken back (with slackcli's error) when it refuses
function M.react()
  local ctx = context()
  if not ctx then return end
  pick_emoji(ctx.ws, function(name)
    whoami(ctx.ws, function(uid)
      local undo, persist = change_reaction(ctx, name, uid, true)
      run(ctx.ws, { 'messages', 'react', '--channel-id', ctx.msg.channel, '--timestamp', ctx.msg.ts, '--emoji', name },
        persist, { on_fail = undo })
    end)
  end)
end

-- domains[ws]: the workspace's domain (acme for acme.slack.com), for links; asked once per nvim
local domains = {}

-- browser(): go, the message opened through its link (the Slack app takes it, else the browser)
function M.browser()
  local ctx = context()
  if not ctx then return end
  local msg = ctx.msg
  if msg.permalink then return vim.ui.open(msg.permalink) end
  local function go(domain)
    local url = string.format('https://%s.slack.com/archives/%s/p%s', domain, msg.channel, msg.ts:gsub('%.', ''))
    if msg.thread_ts and msg.thread_ts ~= msg.ts then url = url .. '?thread_ts=' .. msg.thread_ts end
    vim.ui.open(url)
  end
  if domains[ctx.ws] then return go(domains[ctx.ws]) end
  run(ctx.ws, { 'team', 'info' }, function(data)
    if not data.domain then return vim.notify('slackcli team info gave no domain', vim.log.levels.ERROR) end
    domains[ctx.ws] = data.domain
    go(data.domain)
  end, { quiet = true })
end

-- files(): the files of the whole thread the cursor is on (the message and its replies) in yazi
-- (user/messages/files), downloaded with `slackcli files download` into a folder of the messages cache
-- (user/messages/cache) the first time and read from after that; a file posted later is fetched when gf is
-- pressed again. The thread is the reader's, else (in a list) asked of slackcli. Files Slack only links to (from
-- Google Drive and the like) and deleted ones have nothing to download and are left out.
function M.files()
  local ctx = context()
  if not ctx then return end
  local row, ws = ctx.row, ctx.ws
  local function go(msgs)
    local wanted, seen = {}, {}
    for _, m in ipairs(msgs) do
      for _, f in ipairs(m.files or {}) do
        if f.id and f.mode ~= 'tombstone' and f.mode ~= 'external' and not f.is_external then
          local name = (f.name or f.title or f.id):gsub('/', '_')
          if seen[name] then name = f.id .. '-' .. name end
          seen[name] = true
          table.insert(wanted, { id = f.id, name = name })
        end
      end
    end
    if #wanted == 0 then return vim.notify('No files in this thread', vim.log.levels.INFO) end
    local dir = cache.folder('slack', ws, 'files:' .. row.channel .. ':' .. (row.thread_ts or row.ts))
    local left = 0
    local function one_done()
      left = left - 1
      if left == 0 then files.show(dir) end
    end
    for _, f in ipairs(wanted) do
      local path = dir .. '/' .. f.name
      if not vim.uv.fs_stat(path) then
        left = left + 1
        run(ws, { 'files', 'download', f.id, '--output', path, '--yes' }, one_done,
          { quiet = true, plain = true, on_fail = one_done })
      end
    end
    if left == 0 then files.show(dir) else vim.api.nvim_echo({ { 'slackcli files download ' .. count(left, 'file') .. '…' } }, false, {}) end
  end
  local shown = ctx.reader and readers[ctx.reader]
  if shown and row_id(shown.row) == row_id(row) then return go(shown.msgs) end
  if (row.replies or 0) == 0 and not (row.thread_ts and row.thread_ts ~= row.ts) then return go({ row }) end
  run(ws, { 'conversations', 'read', row.channel, '--thread-ts', row.thread_ts or row.ts, '--limit', '200' },
    function(data) go(#(data.messages or {}) > 0 and data.messages or { row }) end)
end

-- page(delta): in a search, the next (1) or previous (-1) page; in a channel, older (1) or newer (-1) messages
function M.page(delta)
  local ctx = context()
  local list = ctx and ctx.list or vim.api.nvim_get_current_buf()
  local state = lists[list]
  if not state then return end
  if state.kind == 'search' then
    if state.page + delta < 1 or (delta > 0 and state.pages and state.page >= state.pages) then return end
    state.page = state.page + delta
  elseif state.kind == 'channel' then
    -- the page ends with the oldest message the list has, shown or hidden by a filter
    if delta > 0 then
      if not state.all[#state.all] then return end
      table.insert(state.latest, state.all[#state.all].ts)
    else
      if #state.latest == 0 then return end
      table.remove(state.latest)
    end
  else
    return
  end
  close_reader(list)
  M.reload(list)
end

-- save_view(): gS, the list saved as a view of its workspace under a name it asks for, so ;#, :Slack and `slack`
-- open it: a line added to this Mac's views_file, its source what the list shows (a source's name, a #channel or
-- a conversation's id, or the search). It saves the place: a source has no way to hold the filters that are on,
-- which the prompt says
function M.save_view()
  local ctx = context()
  local state = lists[ctx and ctx.list or vim.api.nvim_get_current_buf()]
  if not state then return end
  local source = sources[state.kind] and state.kind or state.kind == 'search' and state.query or
      (state.name or ''):match('^#') and state.name or state.channel
  local named = filters.takes(state.kind) and on_names(state.ws) or {}
  local without = #named > 0 and (' (without ' .. table.concat(named, ', ') .. ')') or ''
  vim.ui.input({ prompt = 'Save ' .. label(state.ws) .. ' ' .. source .. without .. ' as: ' }, function(name)
    name = name and vim.trim(name)
    if not name or name == '' then return end
    for _, v in ipairs(views({ state.ws })) do
      if v.name == name then
        vim.notify(label(state.ws) .. ' has a view named ' .. name .. ' already', vim.log.levels.ERROR)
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
    local function quote(t) return "'" .. t:gsub('\\', '\\\\'):gsub("'", "\\'") .. "'" end
    table.insert(lines, close, string.format('  { %s, %s, %s },', quote(name), quote(state.ws), quote(source)))
    vim.fn.writefile(lines, views_file)
    state.title = name
    render(ctx and ctx.list or vim.api.nvim_get_current_buf())
    vim.notify('Saved the view ' .. name .. ' (' .. vim.fn.fnamemodify(views_file, ':~') .. ')', vim.log.levels.INFO)
  end)
end

-- search(): g/, a search of the list's workspace in Slack's own language (from:@alice in:#deploys has:link
-- after:2026-11-01 "a phrase"), listed in a list of its own; from a channel it starts with in:<channel>
function M.search()
  local ctx = context()
  local state = lists[ctx and ctx.list or vim.api.nvim_get_current_buf()]
  if not state then return M.workspaces(function(found) M.open(found[1], 'search', '') end) end
  local default = state.kind == 'search' and state.query or state.kind == 'channel' and
      (state.name:match('^#') and 'in:' .. state.name .. ' ' or '') or ''
  vim.ui.input({ prompt = 'Search ' .. label(state.ws) .. ': ', default = default }, function(query)
    query = query and vim.trim(query)
    if not query or query == '' then return end
    M.open(state.ws, 'search', query)
  end)
end

-- close(): in a list, closes its tab (or the buffer, in the last tab) with its reader; in a reader, the reader
function M.close()
  local buf = vim.api.nvim_get_current_buf()
  if readers[buf] then return close_reader(readers[buf].list) end
  close_reader(buf)
  require('user.messages.sidebar').hide()
  if #vim.api.nvim_list_tabpages() > 1 and #vim.api.nvim_tabpage_list_wins(0) == 1 then vim.cmd.tabclose() end
  if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
end

-- people[ws] = { at, list }: the workspace's users as { id, name (the handle), real_name }, the people @ can name in
-- a message you write (user/slack/mentions, user/slack/complete): `users list` for the active ones, asked once per
-- nvim (the first time a write buffer opens) and kept in the messages cache (key users) for a day. people_waiting[ws]
-- holds what waits for an ask that is running.
local people, people_waiting = {}, {}
cache.on_clear('slack', function() for k in pairs(people) do people[k] = nil end end)

-- load_people(ws, on_done): on_done(list) with the workspace's people: at once when they are known (asked again in
-- the background when a day old), else once Slack has answered ({} when it refused: the mentions then stay text)
local function load_people(ws, on_done)
  local have = people[ws]
  if not have then
    local list, at = cache.get('slack', ws, 'users')
    if type(list) == 'table' then
      have = { at = at, list = list }
      people[ws] = have
    end
  end
  local fresh = have and os.time() - (have.at or 0) < 86400
  if have and on_done then on_done(have.list) end
  if fresh then return end
  if people_waiting[ws] then
    if not have and on_done then table.insert(people_waiting[ws], on_done) end
    return
  end
  people_waiting[ws] = (not have and on_done) and { on_done } or {}
  local function finish(list)
    local waiting = people_waiting[ws]
    people_waiting[ws] = nil
    for _, fn in ipairs(waiting) do fn(list) end
  end
  run(ws, { 'users', 'list', '--status', 'active', '--limit', '10000', '--fields', 'id,name,real_name,status' }, function(data)
    local list = {}
    for _, u in ipairs(data.users or {}) do
      if u.id and u.status ~= 'DEACTIVATED' then
        table.insert(list, { id = u.id, name = u.name, real_name = u.real_name })
      end
    end
    people[ws] = { at = os.time(), list = list }
    cache.put('slack', ws, 'users', list)
    finish(list)
  end, { quiet = true, on_fail = function() finish(have and have.list or {}) end })
end

-- channel_entries(ws): the workspace's channels as { id, name } without the #, from the conversations ;# lists
-- (DMs and group DMs, which # can't name, are left out)
local function channel_entries(ws)
  local out = {}
  for _, c in ipairs((cached(ws) or {}).entries or {}) do
    if c.name:sub(1, 1) == '#' then table.insert(out, { id = c.id, name = c.name:sub(2) }) end
  end
  return out
end

-- load_own_emoji(ws, on_done): the workspace's own emoji names in own_emoji, asked once per nvim, then on_done()
local function load_own_emoji(ws, on_done)
  if own_emoji[ws or ''] then return on_done() end
  run(ws, { 'emoji', 'list', '--fields', 'name' }, function(data)
    own_emoji[ws or ''] = vim.tbl_map(function(e) return e.name end, data.emoji or {})
    on_done()
  end, { quiet = true, on_fail = on_done })
end

-- write_data(buf): what the write buffer's completion offers (user/slack/complete): { people, channels, emoji (name
-- = character), own }; nil for a buffer that isn't a write buffer
function M.write_data(buf)
  local state = writes[buf]
  if not state then return nil end
  emoji_names = emoji_names or require('user.slack.emoji')
  return { people = (people[state.ws] or {}).list or {}, channels = channel_entries(state.ws), emoji = emoji_names,
    own = own_emoji[state.ws or ''] or {} }
end

-- open_write(state, title, split): a buffer to write a message in, opened with split (an Ex command); its
-- winbar says which workspace and where it goes, its status line is the lists' (the workspace and where, the
-- last error: markdown.slack, as the reader's), and :w hands it to finish
local function open_write(state, title, split)
  state.title, state.split = title, split
  vim.cmd(split)
  local buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_win_set_buf(0, buf)
  vim.api.nvim_buf_set_name(buf, 'slack://write/' .. buf)
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile = 'acwrite', 'wipe', false
  vim.bo[buf].filetype = 'markdown.slack'
  -- the completion source (user/slack/complete) offers its @, # and : only in this buffer; the people, the
  -- channels and the emoji it names are asked for now, so they are there by the time one is typed
  vim.b[buf].slack_write = true
  M.warm_write(state.ws)
  local where = label(state.ws) .. ': ' .. title
  look.window(vim.api.nvim_get_current_win(), 'write', { key = 'slack:' .. state.ws, title = function() return where end,
    span = function() end })
  vim.wo.winbar = ' ' .. where:gsub('%%', '%%%%') .. '   %#MessagesQuiet#' ..
    (state.edit and ':w saves the change' or ':w sends') .. ' · :q! drops it'
  vim.wo.fillchars = 'eob: '
  writes[buf] = state
  vim.api.nvim_create_autocmd('BufWipeout', { buffer = buf, callback = function() writes[buf] = nil end })
  vim.api.nvim_create_autocmd('BufWriteCmd', { buffer = buf, callback = function() M.finish(buf) end })
end

-- write(kind[, ws, channel]): r replies in the message's thread, c writes a new message in its channel;
-- with ws and channel ({ id, name }, from ,#'s picker), a new message there. In the waiting list r on your own
-- message in a DM writes the nudge in the DM itself
function M.write(kind, ws, channel)
  if channel then
    return open_write({ ws = ws, channel = channel.id }, 'to ' .. channel.name, 'tabnew')
  end
  local ctx = context()
  if not ctx then return end
  local msg = ctx.msg
  local kind_of = lists[ctx.list].kind
  if kind == 'reply' and kind_of == 'waiting' and not msg.thread_ts and msg.ts == ctx.row.ts then
    -- a nudge to your own message in a DM: in the DM, not in a thread under it
    open_write({ ws = ctx.ws, channel = msg.channel, list = ctx.list }, 'nudge ' .. ctx.row.cname, 'belowright split')
    local draft = tasks.draft(ctx.row.waiting)
    if draft then vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(draft, '\n', { plain = true })) end
  elseif kind == 'reply' then
    open_write({ ws = ctx.ws, channel = msg.channel, thread_ts = msg.thread_ts or msg.ts, list = ctx.list,
      reader = ctx.reader }, 'reply in the thread in ' .. ctx.row.cname, 'belowright split')
    -- a task in Later (or a waiting list's nudge) the inbox agent drafted an answer to: the reply starts from
    -- the draft (user/messages/tasks)
    local draft = (kind_of == 'saved' or kind_of == 'waiting') and tasks.draft(tasks.key_saved(ctx.ws, ctx.row.channel, ctx.row.ts))
    if draft then vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(draft, '\n', { plain = true })) end
  else
    open_write({ ws = ctx.ws, channel = msg.channel, list = ctx.list }, 'to ' .. ctx.row.cname, 'belowright split')
  end
end

-- close_write(buf): the write buffer and its windows closed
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

-- show_sent(state, body): the message just sent, on screen before Slack has it: as the thread's newest reply in
-- the reader, or, for a new message in a channel's list, as its newest row; returns undo(), which takes it away
local function show_sent(state, body)
  local sent = { ts = string.format('%d.000000', os.time()), user = me[state.ws], username = 'you', text = body }
  local reader = state.reader and readers[state.reader]
  if state.thread_ts and reader and (reader.row.thread_ts or reader.row.ts) == state.thread_ts then
    local msgs, buf = reader.msgs, state.reader
    table.insert(msgs, sent)
    redraw(buf, msgs)
    return function()
      for i, m in ipairs(msgs) do if m == sent then table.remove(msgs, i) break end end
      redraw(buf, msgs)
    end
  end
  local list = state.list and lists[state.list]
  if not state.thread_ts and list and list.kind == 'channel' and list.channel == state.channel and #list.latest == 0 then
    local row = row_of(sent, state.channel, list.name)
    table.insert(list.all, 1, row)
    narrow(state.list)
    render(state.list)
    return function()
      for i, r in ipairs(list.all) do if r == row then table.remove(list.all, i) break end end
      if vim.api.nvim_buf_is_valid(state.list) then
        narrow(state.list)
        render(state.list)
      end
    end
  end
  return function() end
end

-- finish(buf): turns the write buffer's @names and #channels into Slack's mentions (user/slack/mentions; the
-- words that match nobody stay text and the question says so), asks Send, Later, Draft or Cancel (Later: later), then
-- posts the text (messages send, the text on stdin) or makes it a Slack draft (messages draft), which waits in
-- Slack's composer, in the app's Drafts, to be sent from there. A draft closes the buffer once Slack has it. A
-- message is sent on screen first: the buffer closes and the message shows as the thread's newest reply, or the
-- channel's newest message, and slackcli is asked after; when it refuses, the message goes from the screen and
-- the buffer opens again with its text (as you typed it), with slackcli's error. Sent, the reader showing the
-- thread reads it again.
function M.finish(buf)
  local state = writes[buf]
  if not state then return end
  local typed = vim.trim(table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n'))
  if typed == '' then return vim.notify('Nothing to send', vim.log.levels.WARN) end
  load_people(state.ws, function(list)
    if not (vim.api.nvim_buf_is_valid(buf) and writes[buf] == state) then return end
    local body, missed = mentions.to_slack(typed, list, channel_entries(state.ws))
    local note = #missed > 0 and ('  (' .. table.concat(missed, ', ') .. ' matches nobody: stays text)') or ''
    if state.edit then return M.save_edit(buf, state, typed, body, note) end
    local choice = vim.fn.confirm('Send this message?' .. note, '&Send\n&Later\n&Draft\n&Cancel', 1)
    vim.cmd.redraw() -- clears the confirm prompt, which would make the next message wait for Enter
    if choice < 1 or choice > 3 then return end
    local draft = choice == 3
    if choice == 2 then return M.later(buf, state, body, note) end
    local args = { 'messages', draft and 'draft' or 'send', '--recipient-id', state.channel, '--message-file', '-' }
    if state.thread_ts then vim.list_extend(args, { '--thread-ts', state.thread_ts }) end
    if draft then
      return run(state.ws, args, function()
        vim.notify('Saved as a draft in Slack' .. note, vim.log.levels.INFO)
        close_write(buf)
      end, { stdin = body })
    end
    local undo = show_sent(state, body)
    close_write(buf)
    run(state.ws, args, function()
      vim.notify('Sent' .. note, vim.log.levels.INFO)
      local reader = state.reader and readers[state.reader]
      if reader and state.thread_ts then M.read(reader.row, reader.list, true) end
      if state.list and not state.thread_ts then reload_soon(state.list) end
    end, { stdin = body, on_fail = function()
      undo()
      open_write(state, state.title, state.split)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(typed, '\n', { plain = true }))
    end })
  end)
end

-- reload_scheduled(ws): the workspace's open scheduled lists read again
function M.reload_scheduled(ws)
  for b, st in pairs(lists) do
    if st.kind == 'scheduled' and st.ws == ws and vim.api.nvim_buf_is_valid(b) then reload_soon(b) end
  end
end

-- later(buf, state, body, note): the Later of :w: a time picked from a short list (user/slack/later: today 17:00
-- while it's before that, tomorrow 09:00, next Monday 09:00) or typed (14:30, tomorrow 8, fri 9). The message
-- (workspace, conversation, thread, text with its mentions made) goes into nvim's queue on disk, and the nvim that
-- prefetches sends it when it is due (start_later), as Send does: slackcli's own scheduling needs an app token.
-- The buffer closes at once and the message line says when it goes. An open scheduled list reads itself again.
function M.later(buf, state, body, note)
  local now = os.time()
  local options = later_mod.options(now)
  local function schedule(at)
    later_mod.add({ ws = state.ws, channel = state.channel, thread_ts = state.thread_ts, text = body, at = at,
      where = state.title })
    vim.notify('Goes ' .. later_mod.describe(at, os.time()) .. ' (' .. state.title .. ') · nvim sends it' .. note,
      vim.log.levels.INFO)
    close_write(buf)
    M.reload_scheduled(state.ws)
  end
  local entries = {}
  for i, o in ipairs(options) do table.insert(entries, string.format('%d\t%s', i, o.label)) end
  -- after :w is over: the picker opened inside the write command didn't keep the focus
  vim.schedule(function() require('fzf-lua').fzf_exec(entries, require('user.fzf-lua.config').picker('send later (or type: 14:30, tomorrow 8, fri 9)', {
    fzf_opts = { ['--no-multi'] = true, ['--delimiter'] = '\t', ['--with-nth'] = '2..' },
    actions = {
      enter = function(selected, opts)
        -- the highlighted entry is what the typed words filtered to: it wins; the typed text is a time of its own
        -- only when no entry matches it (later.pick)
        local typed = opts.last_query and vim.trim(opts.last_query) or ''
        local entry = selected and selected[1] and selected[1]:match('^(%d+)')
        local at, why = later_mod.pick(typed, entry and (options[tonumber(entry)] or {}).at, os.time())
        if not at then return vim.notify(why or 'Pick a time', vim.log.levels.WARN) end
        schedule(at)
      end,
    },
  })) end)
end

-- Sending what Later queued. start_later() (called by prefetch, so in the nvims that prefetch: one with a UI,
-- started without files or that opened a Slack list) checks the queue 5 seconds after it starts and then every
-- minute, and sends what is due with `messages send`, the text on stdin, as Send does. Two nvims never send one
-- message: later_mod.claim moves its file, and only the nvim whose rename worked sends it. A refusal is shown and
-- the message stays in the queue (it is tried again after 10 minutes); one that goes late (nvim wasn't running
-- at the time) says so: `sent 2 h late`. Quitting while any goes within the hour says they stay queued.
local later_timer, later_failed = nil, {}

function M.send_due()
  local now = os.time()
  for _, m in ipairs(later_mod.due(later_mod.list(), now)) do
    if not (later_failed[m.id] and now - later_failed[m.id] < 600) then
      local msg = later_mod.claim(m.id)
      if msg then
        local args = { 'messages', 'send', '--recipient-id', msg.channel, '--message-file', '-' }
        if msg.thread_ts then vim.list_extend(args, { '--thread-ts', msg.thread_ts }) end
        run(msg.ws, args, function()
          later_mod.finish(msg.id)
          later_failed[msg.id] = nil
          local late = later_mod.late(msg.at, os.time())
          vim.notify('Sent (' .. (msg.where or 'a queued message') .. ')' .. (late ~= '' and (' · ' .. late) or ''),
            vim.log.levels.INFO)
          M.reload_scheduled(msg.ws)
        end, { stdin = msg.text, quiet = true, on_fail = function()
          later_mod.release(msg.id)
          later_failed[msg.id] = os.time()
        end })
      end
    end
  end
end

function M.start_later()
  if later_timer then return end
  later_timer = vim.uv.new_timer()
  later_timer:start(5000, 60000, vim.schedule_wrap(M.send_due))
  vim.api.nvim_create_autocmd('VimLeavePre', { group = vim.api.nvim_create_augroup('user.slack.later', { clear = true }),
    callback = function()
      local soon = later_mod.soon(later_mod.list(), os.time(), 3600)
      if #soon > 0 then
        vim.notify(#soon .. (#soon == 1 and ' queued Slack message goes' or ' queued Slack messages go') ..
          ' within the hour and stays queued: it is sent when a Slack nvim runs again', vim.log.levels.WARN)
      end
    end })
end

-- Your own messages: E edits one (the write buffer, holding its text with the mentions back as @names), dd deletes
-- one. Both act on the message under the cursor (in the reader a reply too, as r and + do) and only on yours:
-- on someone else's they say so and change nothing.

-- change_text(ws, channel, ts, text): the message's text set to text everywhere nvim shows it, at once: the rows of
-- the workspace's lists and the messages of the readers (redrawn). Returns undo(), which puts the old text back,
-- and persist(), which keeps what the lists and threads show in the cache once Slack took the change.
local function change_text(ws, channel, ts, text)
  local old, bufs, readers_hit = {}, {}, {}
  for buf, st in pairs(lists) do
    if st.ws == ws then
      for _, r in ipairs(st.all) do
        if r.channel == channel and r.ts == ts then
          table.insert(old, { r, r.text })
          r.text = text
          bufs[buf] = true
        end
      end
    end
  end
  for buf, rd in pairs(readers) do
    local st = lists[rd.list]
    if st and st.ws == ws and rd.row.channel == channel then
      for _, m in ipairs(rd.msgs) do
        if m.ts == ts then
          table.insert(old, { m, m.text })
          m.text = text
          readers_hit[buf] = rd.msgs
        end
      end
    end
  end
  local function draw()
    for buf in pairs(bufs) do
      if vim.api.nvim_buf_is_valid(buf) then render(buf) end
    end
    for buf, msgs in pairs(readers_hit) do
      if vim.api.nvim_buf_is_valid(buf) then redraw(buf, msgs) end
    end
  end
  draw()
  return function()
    for _, o in ipairs(old) do o[1].text = o[2] end
    draw()
  end, function()
    for buf in pairs(bufs) do
      local st = lists[buf]
      local key = st and result_key(st)
      if key then remember(st, st.all, (results[key] or {}).more) end
    end
    for buf, msgs in pairs(readers_hit) do
      local rd = readers[buf]
      if rd and rd.msgs == msgs then save_thread(ws, rd.row, msgs) end
    end
  end
end

-- yours(ctx, what, on_yours): on_yours(uid) when the message ctx names is yours; else the message line says it is
-- someone else's and what you wanted ("edit") isn't done
local function yours(ctx, what, on_yours)
  whoami(ctx.ws, function(uid)
    if ctx.msg.user == uid then return on_yours(uid) end
    vim.notify("That isn't your message: you can only " .. what .. ' your own', vim.log.levels.INFO)
  end)
end

-- edit(): E, your own message (the list's row, or in the reader the message under the cursor) in a write buffer, its
-- text in Slack's markup with the mentions as @names; :w asks Save or Cancel (save_edit). The bar says `edit your
-- message in #channel`.
function M.edit()
  local cur = vim.api.nvim_get_current_buf()
  if lists[cur] and lists[cur].kind == 'scheduled' then return M.edit_queued(cur) end
  local ctx = context(true)
  if not ctx then return end
  yours(ctx, 'edit', function()
    load_people(ctx.ws, function(list)
      local msg = ctx.msg
      local text = mentions.to_text(msg.text or '', list, channel_entries(ctx.ws))
      open_write({ ws = ctx.ws, channel = msg.channel, list = ctx.list, reader = ctx.reader,
        edit = { ts = msg.ts, original = vim.trim(text) } }, 'edit your message in ' .. conv(ctx.ws, ctx.row), 'belowright split')
      vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(text, '\n', { plain = true }))
      vim.bo.modified = false
    end)
  end)
end

-- save_edit(buf, state, typed, body, note): :w of an edit buffer, once its mentions are made: asks Save or Cancel,
-- then shows the new text at once and runs `messages edit`, the way + shows a chip before Slack has it; when slackcli
-- refuses, the old text comes back and the buffer opens again with what you typed, with slackcli's error.
-- typed is the buffer's text, body what goes to Slack, note what the Save question adds (words that matched nobody).
function M.save_edit(buf, state, typed, body, note)
  if typed == state.edit.original then return vim.notify('Nothing changed', vim.log.levels.INFO) end
  local choice = vim.fn.confirm('Save this change?' .. note, '&Save\n&Cancel', 1)
  vim.cmd.redraw()
  if choice ~= 1 then return end
  if state.edit.queued then
    -- a message waiting in nvim's queue: only its file changes
    local ok, why = later_mod.update(state.edit.queued, body)
    if not ok then
      -- it was claimed (or sent, or cancelled) while you wrote: nothing was written, and the buffer stays so the text isn't lost
      M.reload_scheduled(state.ws)
      return vim.notify((why == 'sending' and 'It is being sent now, with the old text: your change was not saved'
        or 'It is no longer queued: your change was not saved') .. '. The text is still in this buffer', vim.log.levels.WARN)
    end
    close_write(buf)
    M.reload_scheduled(state.ws)
    return vim.notify('Changed: nvim sends the new text at the same time' .. note, vim.log.levels.INFO)
  end
  local undo, persist = change_text(state.ws, state.channel, state.edit.ts, body)
  close_write(buf)
  run(state.ws, { 'messages', 'edit', '--channel-id', state.channel, '--timestamp', state.edit.ts, '--message-file', '-' },
    function()
      vim.notify('Edited' .. note, vim.log.levels.INFO)
      persist()
    end, { stdin = body, on_fail = function()
      undo()
      open_write(state, state.title, state.split)
      vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(typed, '\n', { plain = true }))
    end })
end

-- delete(): dd, your own message deleted, after a y/N (default N) that says it can't be taken back: Slack has no
-- undo and u doesn't undo it either. At once the row leaves the list (the reader moves on, as after e's ]]) or, for
-- a reply in the reader, the reply leaves the thread; then `messages delete` runs, and when slackcli refuses it
-- all comes back with slackcli's error.
function M.delete()
  local list = vim.api.nvim_get_current_buf()
  if lists[list] and lists[list].kind == 'scheduled' then return M.cancel_scheduled(list) end
  local ctx = context(true)
  if not ctx then return end
  yours(ctx, 'delete', function()
    local msg = ctx.msg
    local first = vim.trim(((msg.text or ''):gsub('%s+', ' ')))
    if vim.fn.strchars(first) > 40 then first = vim.fn.strcharpart(first, 0, 40) .. '…' end
    local choice = vim.fn.confirm('Delete your message "' .. first .. "\"?  Slack can't take it back, and u can't undo it.", '&Yes\n&No', 2)
    vim.cmd.redraw()
    if choice ~= 1 then return end
    local undo, settle
    if msg.ts == ctx.row.ts then
      local here = row_id(ctx.row)
      undo, settle = after(ctx, function(r) return row_id(r) == here end)
    else
      -- a reply in the reader: it leaves the thread, and the row's count of replies goes down by one
      local m, reader = find_msg(ctx)
      local at
      for i, x in ipairs(reader and reader.msgs or {}) do if x == m then at = i end end
      if at then
        local msgs, replies = reader.msgs, ctx.row.replies
        table.remove(msgs, at)
        ctx.row.replies = math.max(0, (replies or 1) - 1)
        redraw(ctx.reader, msgs)
        render(ctx.list)
        settle = function() end
        undo = function()
          table.insert(msgs, at, m)
          ctx.row.replies = replies
          redraw(ctx.reader, msgs)
          if vim.api.nvim_buf_is_valid(ctx.list) then render(ctx.list) end
        end
      end
    end
    cache.remove('slack', ctx.ws, thread_key(ctx.row))
    run(ctx.ws, { 'messages', 'delete', '--channel-id', msg.channel, '--timestamp', msg.ts, '--yes' }, function()
      if settle then settle() end
      vim.notify("Deleted  ·  it can't be taken back, u doesn't undo it", vim.log.levels.INFO)
    end, { on_fail = function() if undo then undo() end end })
  end)
end

-- cancel_scheduled(list): dd in the scheduled list: the message under the cursor cancelled, after a y/N that says when
-- and where it would have gone. The row leaves at once, then `messages delete-scheduled` runs and the row
-- comes back, with slackcli's error, if Slack refuses (it won't cancel in the last 60 seconds before the post).
function M.cancel_scheduled(list)
  local state = lists[list]
  local row = state and state.rows[vim.fn.line('.')]
  if not row then return end
  local queued = row.queued
  local choice = vim.fn.confirm('Cancel the message for ' .. conv(state.ws, row) .. ' that goes ' ..
    later_mod.describe(row.post_at or tonumber(row.ts), os.time()) .. '?  It will not be sent' ..
    (queued and ' (u brings it back).' or '.'), '&Yes\n&No', 2)
  vim.cmd.redraw()
  if choice ~= 1 then return end
  local here = row_id(row)
  local ctx = { list = list, ws = state.ws, row = row, msg = row }
  local undo, settle = after(ctx, function(r) return row_id(r) == here end)
  if queued then
    -- nvim's own queue: the file goes, and u puts the message back in it
    local ok, why = later_mod.remove(queued.id)
    if not ok then
      undo()
      M.reload_scheduled(state.ws)
      return vim.notify(why == 'sending' and 'It is being sent now: not cancelled' or 'It is no longer queued: it was sent or cancelled already',
        vim.log.levels.WARN)
    end
    settle()
    remember_undo({ ws = state.ws, cname = conv(state.ws, row), requeue = queued, rows = undo })
    return vim.notify('Cancelled: it will not be sent  ·  u undoes', vim.log.levels.INFO)
  end
  run(state.ws, { 'messages', 'delete-scheduled', row.scheduled_id, '--yes' }, function()
    settle()
    vim.notify('Cancelled: it will not be sent', vim.log.levels.INFO)
  end, { on_fail = undo })
end

-- edit_queued(list): E in the scheduled list: a message nvim holds for Later, its text in the write buffer with the
-- mentions back as @names; :w asks Save or Cancel (save_edit) and changes the queued file. Slack's own scheduled
-- messages can't be edited from here: cancel it and write it again.
function M.edit_queued(list)
  local state = lists[list]
  local row = state and state.rows[vim.fn.line('.')]
  if not row then return end
  if not row.queued then
    return vim.notify("Slack's own scheduled message can't be edited here: dd cancels it, then write it again", vim.log.levels.INFO)
  end
  load_people(state.ws, function(people_list)
    local text = mentions.to_text(row.queued.text or '', people_list, channel_entries(state.ws))
    open_write({ ws = state.ws, channel = row.channel, list = list,
      edit = { queued = row.queued.id, original = vim.trim(text) } },
      'edit the message that goes ' .. later_mod.describe(row.post_at, os.time()) .. ' (' .. conv(state.ws, row) .. ')',
      'belowright split')
    vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(text, '\n', { plain = true }))
    vim.bo.modified = false
  end)
end

-- list_all(ws, types, mine, on_done, on_fail): every page of `conversations list --types <types>`, then
-- on_done(entries) with the ones you're in (channels you joined, every DM and group DM) as { id, name }; not
-- an archived one (a DM with a deactivated account is archived, and --exclude-archived lets DMs through), as
-- it takes no message. Your DM with yourself (mine(): your user id, once known) is @you.
local function list_all(ws, types, mine, on_done, on_fail)
  local all = {}
  local function page(cursor)
    local args = { 'conversations', 'list', '--types', types, '--exclude-archived', '--limit', '1000',
      '--fields', 'id,name,user,is_im,is_mpim,is_member,is_archived' }
    if cursor then vim.list_extend(args, { '--cursor', cursor }) end
    run(ws, args, function(data)
      for _, c in ipairs(data.conversations or {}) do
        if (c.is_member or c.is_im or c.is_mpim) and not c.is_archived then
          table.insert(all, { id = c.id, name = (c.is_im and mine and c.user == mine()) and '@you' or conversation_name(ws, c) })
        end
      end
      if type(data.next_cursor) == 'string' and data.next_cursor ~= '' then return page(data.next_cursor) end
      on_done(all)
    end, { quiet = true, on_fail = on_fail })
  end
  page()
end

-- load(ws, on_done): on_done(entries) with the workspace's conversations: at once from memory or the cache file
-- (listed again in the background when a day old); without either, once they're listed, which takes a while
-- and says so. Channels and DMs are listed side by side; if either fails, the old list stays.
local function load(ws, on_done)
  local have = cached(ws)
  if have then on_done(have.entries) end
  if have and os.time() - (have.at or 0) < 86400 then return end
  if refreshing[ws] then
    if not have then
      vim.notify('Still listing ' .. label(ws) .. "'s channels and DMs", vim.log.levels.INFO)
      on_done({})
    end
    return
  end
  refreshing[ws] = true
  if not have then
    vim.notify('Listing ' .. label(ws) .. "'s channels and DMs: a few minutes the first time, then kept", vim.log.levels.INFO)
  end
  local parts, failed = {}, false
  local function part(i)
    return function(list)
      if failed then return end
      parts[i] = list
      if not (parts[1] and parts[2]) then return end
      refreshing[ws] = nil
      local entries = vim.list_extend(parts[1], parts[2])
      table.sort(entries, function(a, b) return a.name:lower() < b.name:lower() end)
      conversations[ws] = { at = os.time(), entries = entries }
      cache.put('slack', ws, 'conversations', entries)
      if not have then on_done(entries) end
    end
  end
  local function fail()
    if failed then return end
    failed, refreshing[ws] = true, nil
    if not have then on_done({}) end
  end
  list_all(ws, 'public_channel,private_channel', nil, part(1), fail)
  -- your id comes long before the DMs' last page does
  whoami(ws, function() end)
  list_all(ws, 'im,mpim', function() return me[ws] end, part(2), fail)
end

-- warm_write(ws): what a write buffer's completion and mentions need, asked in the background when one opens: the
-- workspace's people, its conversations (the channels # names; listed already for ;#, else a few minutes the first
-- time) and its own emoji
function M.warm_write(ws)
  load_people(ws)
  load(ws, function() end)
  load_own_emoji(ws, function() end)
end

-- pick([title, on_pick]): every workspace's saved views (views: ★ unread, threads, …), then its filters (○ DMs,
-- each the unread list with that filter alone on) and the conversations you're in (#channels, @DMs and @group
-- DMs: @ narrows to DMs) in a picker, as "workspace  #channel"; Enter opens the one picked as a list, or calls
-- on_pick(ws, { id, name }) with a conversation (,# writes to it). The workspaces are asked at once.
function M.pick(title, on_pick)
  M.workspaces(function(found)
    local per, left = {}, #found
    local function show()
      local entries, picked = {}, {}
      if not on_pick then
        local fs, vs = filters.split(views(found))
        for _, v in ipairs(vs) do
          table.insert(picked, { v.ws, 'view', v })
          table.insert(entries, string.format('%d\t★ %s  %s', #picked, v.ws, v.name))
        end
        for _, v in ipairs(fs) do
          table.insert(picked, { v.ws, 'view', v })
          table.insert(entries, string.format('%d\t○ %s  %s', #picked, v.ws, v.name))
        end
      end
      for i, ws in ipairs(found) do
        for _, c in ipairs(per[i] or {}) do
          table.insert(picked, { ws, 'channel', c })
          table.insert(entries, string.format('%d\t%s  %s', #picked, ws, c.name))
        end
      end
      require('fzf-lua').fzf_exec(entries, require('user.fzf-lua.config').picker(title or 'slack', {
        fzf_opts = { ['--no-multi'] = true, ['--delimiter'] = '\t', ['--with-nth'] = '2..' },
        actions = {
          enter = function(selected)
            local p = selected[1] and picked[tonumber(selected[1]:match('^(%d+)'))]
            if not p then return end
            if on_pick then
              if p[2] == 'channel' then on_pick(p[1], p[3]) end
            elseif p[2] == 'view' then
              open_source(p[1], p[3].source, p[3].name)
            else
              M.open(p[1], p[2], p[3])
            end
          end,
        },
      }))
    end
    for i, ws in ipairs(found) do
      load(ws, function(entries)
        if per[i] then return end -- listed again in the background: the picker is already open
        per[i], left = entries, left - 1
        if left == 0 then show() end
      end)
    end
  end)
end

-- link(): gx in the reader: opens the link under the cursor (the text shows only its label, the address is kept
-- in readers[buf].links); elsewhere, or off a link, the address under the cursor
function M.link()
  local buf = vim.api.nvim_get_current_buf()
  local pos = vim.api.nvim_win_get_cursor(0)
  for _, k in ipairs((readers[buf] or {}).links or {}) do
    if k[1] == pos[1] - 1 and pos[2] >= k[2] and pos[2] < k[3] then return vim.ui.open(k[4]) end
  end
  local word = vim.fn.expand('<cfile>')
  if word:match('^%a[%w+.-]*://') then vim.ui.open(word) end
end

-- a window that changed width lays its list or reader out again for it
vim.api.nvim_create_autocmd('WinResized', { group = vim.api.nvim_create_augroup('user.slack.resize', { clear = true }),
  callback = function()
    for _, win in ipairs(vim.v.event.windows or {}) do
      local buf = vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win)
      if buf and lists[buf] then render(buf) end
      local r = buf and readers[buf]
      if r and lists[r.list] then show(r.list, r.row, r.msgs, true) end
    end
  end })

return M
