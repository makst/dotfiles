-- The times "Later" offers when you :w a Slack message (user/slack/chat, picked in a list, or typed): pure
-- functions over a time `now` (os.time()), local time, no slackcli call. Used by user/slack/chat and
-- checks/nvim.lua (later).
--
--   later.options(now)       { { label, at } }: today 17:00 (only while it is before 17:00), tomorrow 09:00 and next
--                            Monday 09:00 (the first Monday two or more days away)
--   later.parse(text, now)   the time typed, as Unix seconds, or nil and why: `14:30` (today, tomorrow when it has
--                            passed), `tomorrow 8`, `tomorrow 8:30`, `today 16`, `fri 9`, `next mon 9:15`, `9pm`,
--                            `2026-12-24 08:00`; a day alone is 09:00. It must be later than now.
--   later.describe(at, now)  the time for the message line: today 17:00, tomorrow 09:00, Fri 5 Dec 09:00 (with the
--                            year when it isn't this one)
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

function M.describe(when, now)
  local day = os.date('%Y-%m-%d', when)
  local clock_text = os.date('%H:%M', when)
  if day == os.date('%Y-%m-%d', now) then return 'today ' .. clock_text end
  if day == os.date('%Y-%m-%d', at(now, 1, 12, 0)) then return 'tomorrow ' .. clock_text end
  local same_year = os.date('%Y', when) == os.date('%Y', now)
  return os.date('%a ', when) .. tonumber(os.date('%d', when)) .. os.date(same_year and ' %b ' or ' %b %Y ', when) .. clock_text
end

return M
