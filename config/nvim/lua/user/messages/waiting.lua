-- Waiting on others, in mail and Slack (docs/himalaya.md and docs/slack.md, "Waiting on others"): what you asked
-- and nobody answered yet. The part both tools share and that asks nothing: which of your messages wait, how
-- old they are, whether a text asks something, a list row's head, and the ones you dropped with e. Used by
-- user/himalaya/mail and user/slack/chat, which ask himalaya and slackcli and pass the answers in, and by
-- checks/nvim.lua (waiting).
--
--   waiting.age(seconds)     '6d', '3h', '45m'
--   waiting.old(seconds)     true past 3 days: those are counted in the sidebar and their age is in the
--                            mentions' colour
--   waiting.asks(text)       whether a message's own part asks something: a ? outside what it quotes (lines
--                            starting with >, everything from an "On … wrote:", "-----Original Message" or
--                            "From:" line on, a signature after "-- ") and outside links and Slack's <…> markup
--   waiting.slack(matches, uid, now)
--                            your messages of a `search messages` answer (Slack's raw matches) that may wait:
--                            they ask (asks), are in a DM or a group DM or are a reply in a thread, are between 2
--                            hours and 7 days old, and are the newest such one of their DM or thread; { channel,
--                            ts, thread_ts, reply, dm, text, match }, newest first (match: the raw match). Whether
--                            someone answered is slack_answered's.
--   waiting.slack_answered(item, msgs, uid)
--                            whether msgs (`conversations read` of the item's thread, or of its DM from just
--                            before it) hold a message after it from someone else (a bot's doesn't count), or,
--                            for a DM's own message, replies under it
--   waiting.mail(sent, inbox, opts)
--                            the mails of sent (your sent mailbox's envelopes) that wait: of the last 14 days,
--                            older than a day, to at least one person (not you, not an address opts.automated
--                            says only sends), and the newest mail of their conversation among sent and inbox.
--                            A conversation is the mails that answer one another (Message-ID, In-Reply-To),
--                            and those of one subject (opts.subject_key) where one is a reply and the inbox
--                            mail is from someone you wrote to. opts = { me, now, stamp (a date as os.time),
--                            subject_key, automated }. Newest first. Whether each asks something needs its
--                            text, which the caller reads (asks).
--   waiting.recipients(envs, opts)
--                            the people envs went to (lower case, without you and the ones that only send),
--                            sorted: whom the inbox is searched for
--   waiting.head(age, mark, whom)
--                            a waiting list's row up to its text: the age right-aligned in 4 columns, the mark
--                            (✉ mail, @ a DM, # a thread), to whom in 16 columns; returns the text and its
--                            columns { age_from, age_to, whom_from, whom_to } (bytes)
--   waiting.entry(ages, id, open, current)
--                            the sidebar's `Waiting` entry in a Triage section (user/messages/sidebar's shape):
--                            its badge how many wait, hot how many of them over 3 days (ages: each one's, in
--                            seconds)
--   waiting.hint             what the message line says on a key a waiting list doesn't take (s, U, M, dd)
--   waiting.nudge            what p asks the inbox agent to draft (user/messages/tasks, hand_over's ask)
--   waiting.dismissed(key) / waiting.dismiss(key, about) / waiting.restore(key)
--                            e in a waiting list drops an item for good, u brings it back
--
-- State, ${XDG_STATE_HOME:-~/.local/state}/inbox-tasks/waiting/ (mode 700), written only here: <key>.json, one
-- per item dropped with e, { key, about, at }; u removes it. Keys are tasks.key_saved's for Slack and
-- triage.key_mail's for mail (user/messages/tasks, user/messages/triage), so p hands an item to the inbox agent
-- under the key r then finds its draft by.
local M = {}

local function dir() return (vim.env.XDG_STATE_HOME or vim.fn.expand('~/.local/state')) .. '/inbox-tasks/waiting' end

function M.age(s)
  -- a Slack time has microseconds: 2 days less a microsecond is still 2 days
  s = math.floor(math.max(0, s or 0) + 0.5)
  if s >= 86400 then return math.floor(s / 86400) .. 'd' end
  if s >= 3600 then return math.floor(s / 3600) .. 'h' end
  return math.max(1, math.floor(s / 60)) .. 'm'
end

function M.old(s) return (s or 0) > 3 * 86400 end

-- quote_start(line): whether the line starts what a mail quotes of the one before
local function quote_start(line)
  return line:match('^%s*On .+ wrote:%s*$') or line:match('^%s*Am .+ schrieb.*:%s*$') or
    line:match('^%s*Le .+ a écrit%s*:%s*$') or line:match('^%-%-%-%-%-+%s*Original Message') or
    line:match('^%-%-%-%-%-+%s*Forwarded message') or line:match('^%s*From: .+') or line:match('^_____+%s*$') or
    line:match('^%-%- ?$')
end

function M.asks(text)
  local own = {}
  for line in ((text or '') .. '\n'):gmatch('([^\n]*)\n') do
    line = line:gsub('\r$', '')
    if quote_start(line) then break end
    if not (line:match('^%s*>') or line:match('^%s*&gt;')) then table.insert(own, line) end
  end
  local s = table.concat(own, '\n'):gsub('<[^>\n]*>', ' '):gsub('%a[%w+.-]*://%S+', ' ')
  return s:find('?', 1, true) ~= nil
end

-- thread_of(m): a search match's thread: its thread_ts, else the one its permalink names
local function thread_of(m)
  return m.thread_ts or (m.permalink or ''):match('[?&]thread_ts=(%d+%.%d+)')
end

function M.slack(matches, uid, now)
  local best = {}
  for _, m in ipairs(matches or {}) do
    local ts, ch = tonumber(m.ts), m.channel or {}
    local thread = thread_of(m)
    local reply = thread ~= nil and thread ~= m.ts
    local dm = ch.is_im or ch.is_mpim or (ch.id or ''):match('^D') ~= nil or (ch.name or ''):match('^mpdm%-') ~= nil
    if ts and ch.id and (m.user == nil or m.user == uid) and now - ts >= 2 * 3600 and now - ts <= 7 * 86400 and
        (dm or reply) and M.asks(m.text) then
      local group = ch.id .. (reply and ('/' .. thread) or '')
      if not best[group] or tonumber(best[group].ts) < ts then
        best[group] = { channel = ch.id, ts = m.ts, thread_ts = reply and thread or nil, reply = reply, dm = dm and true or false,
          text = m.text, match = m }
      end
    end
  end
  local out = vim.tbl_values(best)
  table.sort(out, function(a, b) return tonumber(a.ts) > tonumber(b.ts) end)
  return out
end

function M.slack_answered(item, msgs, uid)
  local at = tonumber(item.ts) or 0
  for _, m in ipairs(msgs or {}) do
    local other = m.user ~= nil and m.user ~= uid and not m.bot_id and m.subtype ~= 'bot_message'
    if other and (tonumber(m.ts) or 0) > at then return true end
    if not item.reply and m.ts == item.ts and (m.reply_count or 0) > 0 then
      if type(m.reply_users) ~= 'table' then return true end
      for _, u in ipairs(m.reply_users) do
        if u ~= uid then return true end
      end
    end
  end
  return false
end

-- emails(list): the addresses of a header's list, lower case
local function emails(list)
  local out = {}
  for _, a in ipairs(list or {}) do
    if a.email then table.insert(out, a.email:lower()) end
  end
  return out
end

local function refs(env)
  local r = env.inReplyTo
  return type(r) == 'table' and r or (type(r) == 'string' and r ~= '' and { r } or {})
end

-- people(env, opts): whom a mail of yours went to that can answer: not you, not a sender that only sends
local function people(env, opts)
  local me = (opts.me or ''):lower()
  return vim.tbl_filter(function(e) return e ~= me and not opts.automated(e) end, emails(env.to))
end

function M.recipients(envs, opts)
  local seen = {}
  for _, env in ipairs(envs) do
    for _, e in ipairs(people(env, opts)) do seen[e] = true end
  end
  local out = vim.tbl_keys(seen)
  table.sort(out)
  return out
end

function M.mail(sent, inbox, opts)
  local now, me = opts.now, (opts.me or ''):lower()
  local all = {}
  for _, e in ipairs(sent or {}) do table.insert(all, { env = e, mine = true, sent = true }) end
  for _, e in ipairs(inbox or {}) do
    local from = e.from and e.from[1] and (e.from[1].email or ''):lower()
    table.insert(all, { env = e, mine = from == me and me ~= '' })
  end
  local parent, by_mid = {}, {}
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
  for i, it in ipairs(all) do
    parent[i] = i
    it.t = opts.stamp(it.env.date) or 0
    if it.env.messageId then by_mid[it.env.messageId] = by_mid[it.env.messageId] or i end
  end
  local by_subject = {}
  for i, it in ipairs(all) do
    for _, r in ipairs(refs(it.env)) do
      if by_mid[r] then union(by_mid[r], i) end
    end
    if it.env.messageId and by_mid[it.env.messageId] ~= i then union(by_mid[it.env.messageId], i) end
    local key, reply = opts.subject_key(it.env.subject)
    it.reply = reply or #refs(it.env) > 0
    if #key >= 4 then
      by_subject[key] = by_subject[key] or {}
      table.insert(by_subject[key], i)
    end
  end
  -- one subject: a mail of yours and one from someone you wrote to (or another of yours to the same people),
  -- when either is a reply
  for _, members in pairs(by_subject) do
    for _, a in ipairs(members) do
      local s = all[a]
      if s.mine then
        local to = {}
        for _, e in ipairs(emails(s.env.to)) do to[e] = true end
        for _, b in ipairs(members) do
          local o = all[b]
          if a ~= b and (s.reply or o.reply) then
            local from = o.env.from and o.env.from[1] and (o.env.from[1].email or ''):lower()
            local first = emails(o.env.to)[1]
            local together = (not o.mine and from and to[from]) or (o.mine and first ~= nil and first == emails(s.env.to)[1])
            if together then union(a, b) end
          end
        end
      end
    end
  end
  local newest = {}
  for i, it in ipairs(all) do
    local root = find(i)
    if not newest[root] or all[newest[root]].t < it.t then newest[root] = i end
  end
  local out = {}
  for _, i in pairs(newest) do
    local it = all[i]
    if it.sent and it.t >= now - 14 * 86400 and it.t <= now - 86400 and #people(it.env, opts) > 0 then
      table.insert(out, it)
    end
  end
  table.sort(out, function(a, b) return a.t > b.t end)
  return vim.tbl_map(function(it) return it.env end, out)
end

-- fit(text, width): text on one line, cut with … or padded to width display columns
local function fit(text, width)
  text = (text or ''):gsub('[\r\n\t]', ' ')
  if vim.fn.strdisplaywidth(text) > width then
    while vim.fn.strdisplaywidth(text) > width - 1 do text = vim.fn.strcharpart(text, 0, vim.fn.strchars(text) - 1) end
    text = text .. '…'
  end
  return text .. string.rep(' ', width - vim.fn.strdisplaywidth(text))
end

function M.head(age, mark, whom)
  local lead = string.format('  %4s  ', age)
  local age_to = #lead - 2
  local head = lead .. mark .. '  '
  local whom_from = #head
  head = head .. fit(whom, 16)
  return head .. '  ', { age_from = age_to - #age, age_to = age_to, whom_from = whom_from, whom_to = #head }
end

function M.entry(ages, id, open, current)
  local old = #vim.tbl_filter(M.old, ages)
  return { id = id, text = 'Waiting', badge = #ages > 0 and tostring(#ages) or nil, hot = old > 0 and tostring(old) or nil,
    unread = #ages > 0, open = open, current = current }
end

M.hint = 'In the waiting list: Enter reads it, r nudges, e drops it (u brings it back), p has the inbox agent draft a nudge'

M.nudge = 'I sent this and nobody has answered yet: draft a short, friendly nudge to send in the same conversation'

local function path(key) return dir() .. '/' .. key:gsub('[^%w%-_.]', '_') .. '.json' end

function M.dismissed(key) return vim.uv.fs_stat(path(key)) ~= nil end

function M.dismiss(key, about)
  vim.fn.mkdir(dir(), 'p', tonumber('700', 8))
  vim.fn.writefile({ vim.json.encode({ key = key, about = about or '', at = os.time() }) }, path(key))
end

function M.restore(key) os.remove(path(key)) end

return M
