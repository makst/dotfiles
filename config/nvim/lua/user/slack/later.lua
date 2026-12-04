-- Slack's Later (:w, then Later), which nvim sends itself: slackcli's scheduling needs an app token and fails with a
-- browser session, so the message waits in a queue on disk and the nvim that prefetches (user/slack/chat,
-- start_later) sends it with `messages send` once it is due. Used by user/slack/chat and checks/nvim.lua (later).
--
-- The times: pure functions over a time `now` (os.time()), local time, no slackcli call.
--   later.options(now)       { { label, at } }: today 17:00 (only while it is before 17:00), tomorrow 09:00 and next
--                            Monday 09:00 (the first Monday two or more days away)
--   later.parse(text, now)   the time typed, as Unix seconds, or nil and why: `14:30` (today, tomorrow when it has
--                            passed), `tomorrow 8`, `tomorrow 8:30`, `today 16`, `fri 9`, `next mon 9:15`, `9pm`,
--                            `2026-12-24 08:00`; a day alone is 09:00. It must be later than now.
--   later.pick(typed, entry_at, now)  the picker's answer: the highlighted entry's time when there is one (the
--                            picker shows only entries the typed words match, so typing `mon` and pressing Enter on
--                            "next Monday 09:00" means that entry), else the typed text parsed
--   later.describe(at, now)  the time for the message line: today 17:00, tomorrow 09:00, Fri 5 Dec 09:00 (with the
--                            year when it isn't this one)
--   later.due(msgs, now)     the queued messages whose time has come, soonest first
--   later.soon(msgs, now, n) the ones that go within n seconds (quitting nvim warns about them)
--   later.late(at, now)      '' when it went on time (under 2 minutes), else '15 min late', '2 h late', '3 days late'
--
-- The queue: one file per message in <stdpath('state')>/messages/slack-later/ (~/.local/state/nvim/messages/
-- slack-later/<id>.json), the directory mode 700 and the files 600, each { id, ws, channel, thread_ts, text, at,
-- where, created }: the workspace's profile, the conversation's id, the thread to answer in (nil for a new
-- message), the text with its mentions made (user/slack/mentions), when it goes (Unix seconds) and how the
-- message line named the place (`to #general`). The functions that touch it:
--   later.add(msg)           writes the message, written whole to a temporary file and renamed, so a reader never
--                            sees half of it; returns its id (msg.id when it has one, so an undone cancel puts the
--                            same message back)
--   later.list()             every queued message, soonest first; a file nobody can read is skipped, and one
--                            claimed over 10 minutes ago (nvim died on it) is put back in the queue; a claim
--                            younger than that is never undone
--   later.update(id, text)   a queued message's text replaced; false and 'sending' when it is being sent now,
--                            false and 'gone' when it isn't queued (nothing is written then)
--   later.remove(id)         a message out of the queue (cancelled); false and why, as update
--   later.claim(id)          the message, moved to <id>.sending so that only one nvim sends it (rename is
--                            atomic), or nil when another has it, or it is gone. The claim time is the file's
--                            mtime, set to now (rename keeps the old one: a message queued an hour ago would
--                            look abandoned the moment it is claimed)
--   later.release(id)        a claimed message put back (Slack refused it: it stays queued)
--   later.finish(id)         a claimed message that went out, its file removed
-- Exception to "nothing deletes for good" (docs/design.md, "Safe to try"): a cancelled message's and a sent one's
-- file is removed with unlink, not moved to the Trash: it is the nvim's own to-do list of private work messages,
-- and a copy in the Trash would sit outside the 700 directory. A cancelled message can be put back by u while
-- nvim runs (later.add with its id).
local M = {}

local day_names = {
  sun = 1, sunday = 1, mon = 2, monday = 2, tue = 3, tues = 3, tuesday = 3, wed = 4, weds = 4, wednesday = 4,
  thu = 5, thur = 5, thurs = 5, thursday = 5, fri = 6, friday = 6, sat = 7, saturday = 7,
}

-- at(now, days, hour, min): the time hour:min, days days after the day of now (os.time normalizes the date and
-- takes the clock change of a day into account)
local function at(now, days, hour, min)
  local d = os.date('*t', now)
  d.day, d.hour, d.min, d.sec, d.isdst = d.day + days, hour, min or 0, 0, nil
  return os.time(d)
end

function M.options(now)
  local out = {}
  local today = at(now, 0, 17, 0)
  if today > now + 60 then table.insert(out, { label = 'today 17:00', at = today }) end
  table.insert(out, { label = 'tomorrow 09:00', at = at(now, 1, 9, 0) })
  local wday = os.date('*t', now).wday
  local ahead = (2 - wday) % 7
  if ahead < 2 then ahead = ahead + 7 end
  table.insert(out, { label = 'next Monday 09:00', at = at(now, ahead, 9, 0) })
  return out
end

-- clock(token): hour and minute of 14:30, 8, 8:30, 9pm, 12:15am, or nil
local function clock(token)
  local h, m, suffix = token:match('^(%d%d?):?(%d*)%s*([ap]?m?)$')
  if not h then return nil end
  if m ~= '' and #m ~= 2 then return nil end
  h, m = tonumber(h), m ~= '' and tonumber(m) or 0
  if suffix == 'am' or suffix == 'pm' then
    if h < 1 or h > 12 then return nil end
    h = h % 12 + (suffix == 'pm' and 12 or 0)
  elseif suffix ~= '' then
    return nil
  end
  if h > 23 or m > 59 then return nil end
  return h, m
end

function M.parse(text, now)
  local words = vim.split(vim.trim((text or ''):lower()), '%s+', { trimempty = true })
  if #words == 0 then return nil, 'type a time: 14:30, tomorrow 8, fri 9' end
  -- the clock is the last word (9pm, or 9 pm as two words), the day the words before it
  local h, m
  if #words >= 2 and (words[#words] == 'am' or words[#words] == 'pm') then
    h, m = clock(words[#words - 1] .. words[#words])
    if h then words[#words], words[#words - 1] = nil, nil end
  else
    h, m = clock(words[#words])
    if h then words[#words] = nil end
  end
  if not h and #words > 0 and not (words[#words]:match('^%a') or words[#words]:match('^%d%d%d%d%-%d%d%-%d%d$')) then
    return nil, 'not a time: ' .. text
  end
  local day = table.concat(words, ' ')
  local cur = os.date('*t', now)
  local when
  if day == '' then
    when = at(now, 0, h, m)
    if when <= now then when = at(now, 1, h, m) end
    return when
  end
  h, m = h or 9, m or 0
  local y, mo, d = day:match('^(%d%d%d%d)%-(%d%d)%-(%d%d)$')
  if y then
    when = os.time({ year = tonumber(y), month = tonumber(mo), day = tonumber(d), hour = h, min = m, sec = 0 })
  elseif day == 'today' then
    when = at(now, 0, h, m)
  elseif day == 'tomorrow' or day == 'tmr' or day == 'tmrw' then
    when = at(now, 1, h, m)
  else
    local named, force_next = day:match('^next%s+(%a+)$'), false
    if named then force_next = true else named = day end
    local n = day_names[named]
    if not n then return nil, 'not a day: ' .. day end
    local ahead = (n - cur.wday) % 7
    if force_next and ahead == 0 then ahead = 7 end
    when = at(now, ahead, h, m)
    if when <= now then when = at(now, ahead + 7, h, m) end
  end
  if when <= now then return nil, 'that time has passed' end
  return when
end

function M.pick(typed, entry_at, now)
  if entry_at then return entry_at end
  if vim.trim(typed or '') == '' then return nil, 'Pick a time' end
  return M.parse(typed, now)
end

function M.describe(when, now)
  local day = os.date('%Y-%m-%d', when)
  local clock_text = os.date('%H:%M', when)
  if day == os.date('%Y-%m-%d', now) then return 'today ' .. clock_text end
  if day == os.date('%Y-%m-%d', at(now, 1, 12, 0)) then return 'tomorrow ' .. clock_text end
  local same_year = os.date('%Y', when) == os.date('%Y', now)
  return os.date('%a ', when) .. tonumber(os.date('%d', when)) .. os.date(same_year and ' %b ' or ' %b %Y ', when) .. clock_text
end

function M.due(msgs, now)
  local out = {}
  for _, m in ipairs(msgs) do
    if m.at <= now then table.insert(out, m) end
  end
  table.sort(out, function(a, b) return a.at < b.at end)
  return out
end

function M.soon(msgs, now, within)
  return vim.tbl_filter(function(m) return m.at <= now + within end, msgs)
end

function M.late(at, now)
  local secs = now - at
  if secs < 120 then return '' end
  if secs < 3600 then return math.floor(secs / 60) .. ' min late' end
  if secs < 86400 then return math.floor(secs / 3600) .. ' h late' end
  local days = math.floor(secs / 86400)
  return days .. (days == 1 and ' day late' or ' days late')
end

M.claim_ttl = 600

local function dir()
  local d = vim.fn.stdpath('state') .. '/messages/slack-later'
  if vim.fn.isdirectory(d) == 0 then vim.fn.mkdir(d, 'p', tonumber('700', 8)) end
  return d
end

function M.add(msg)
  msg = vim.deepcopy(msg)
  msg.id = msg.id or string.format('%d-%s', msg.at, vim.fn.sha256(tostring(vim.uv.hrtime()) .. (msg.text or '')):sub(1, 8))
  msg.created = msg.created or os.time()
  local path, tmp = dir() .. '/' .. msg.id .. '.json', dir() .. '/' .. msg.id .. '.tmp'
  local fd = assert(vim.uv.fs_open(tmp, 'w', tonumber('600', 8)))
  vim.uv.fs_write(fd, vim.json.encode(msg))
  vim.uv.fs_close(fd)
  assert(vim.uv.fs_rename(tmp, path))
  return msg.id
end

local function read(path)
  local f = io.open(path)
  if not f then return nil end
  local text = f:read('*a')
  f:close()
  local ok, msg = pcall(vim.json.decode, text)
  if ok and type(msg) == 'table' and msg.id and tonumber(msg.at) and msg.channel and msg.ws then return msg end
  return nil
end

function M.list()
  local d = dir()
  local out = {}
  for name, kind in vim.fs.dir(d) do
    if kind == 'file' and name:match('%.sending$') then
      -- the claim time is the mtime (claim sets it); only an old claim is an nvim that died
      local stat = vim.uv.fs_stat(d .. '/' .. name)
      local json = d .. '/' .. name:gsub('%.sending$', '.json')
      if stat and os.time() - stat.mtime.sec > M.claim_ttl and not vim.uv.fs_stat(json) then
        vim.uv.fs_rename(d .. '/' .. name, json)
      end
    end
  end
  for name, kind in vim.fs.dir(d) do
    if kind == 'file' and name:match('%.json$') then
      local msg = read(d .. '/' .. name)
      if msg then table.insert(out, msg) end
    end
  end
  table.sort(out, function(a, b) return a.at < b.at end)
  return out
end

-- gone_why(id): why a queued message can't be changed: 'sending' (claimed) or 'gone'
local function gone_why(id)
  return vim.uv.fs_stat(dir() .. '/' .. id .. '.sending') and 'sending' or 'gone'
end

function M.update(id, text)
  local msg = read(dir() .. '/' .. id .. '.json')
  if not msg then return false, gone_why(id) end
  msg.text = text
  M.add(msg)
  -- claimed between the read and the write: the write made a second queued copy, so take it back
  if vim.uv.fs_stat(dir() .. '/' .. id .. '.sending') then
    vim.uv.fs_unlink(dir() .. '/' .. id .. '.json')
    return false, 'sending'
  end
  return true
end

function M.remove(id)
  if vim.uv.fs_unlink(dir() .. '/' .. id .. '.json') then return true end
  return false, gone_why(id)
end

function M.claim(id)
  local d = dir()
  local now = os.time()
  -- the mtime is touched before the rename (which keeps it) and after, so the claim never looks old
  vim.uv.fs_utime(d .. '/' .. id .. '.json', now, now)
  if not vim.uv.fs_rename(d .. '/' .. id .. '.json', d .. '/' .. id .. '.sending') then return nil end
  vim.uv.fs_utime(d .. '/' .. id .. '.sending', now, now)
  return read(d .. '/' .. id .. '.sending')
end

function M.release(id)
  local d = dir()
  return vim.uv.fs_rename(d .. '/' .. id .. '.sending', d .. '/' .. id .. '.json') ~= nil
end

function M.finish(id) return vim.uv.fs_unlink(dir() .. '/' .. id .. '.sending') ~= nil end

return M
