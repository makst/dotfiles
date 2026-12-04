-- Mail's filters: search terms switched on and off over the list on the right (the sidebar's Filters section),
-- added to the search of the place the list shows (a mailbox, a sender, the triage list, a saved view). Pure
-- functions, no himalaya call, no buffer. Used by user/himalaya/mail (the search it asks himalaya, the counts
-- of the sidebar's Filters and Senders, a row leaving a list it no longer matches) and checks/nvim.lua
-- (filters). A filter is a line of the views file whose mailbox is '*' (docs/himalaya.md, "Saved views").
--
--   filters.split(views)            the views file's lines in two lists: filters (mailbox '*') and views (any
--                                   other mailbox), each in the file's order
--   filters.words(search)           the search's words: split on spaces outside "quotes", a phrase one word
--   filters.compose(search, terms)  the place's search with each filter's search (terms, a list) added after
--                                   it: a word the search has already isn't added again, a search with `or`
--                                   is put in ( ) so the added words hold for all of it; nil when both are empty
--   filters.stamp(iso)              himalaya's date (2026-11-26T10:00:00Z, or with an offset) as unix time; nil
--                                   when it isn't one
--   filters.test(search, env, now)  whether the envelope matches the search: true, false, or nil when a word is
--                                   one nvim can't test on an envelope (see test below)
--   filters.testable(search)        whether every word of the search is one test can read (the flags,
--                                   has:attachment, date:)
--   filters.keep(envs, searches, now)
--                                   the envelopes that match every search, in their order; nil when one can't
--                                   be tested
--   filters.sets_aside(place)       whether a list leaves out the Feed and the Paper trail: place = { inbox,
--                                   kind, query, view }, inbox true for the INBOX mailbox, query the place's
--                                   own search, view the search a view opened it with. True for the inbox as
--                                   it is (with the filters) and opened as a view (unread, triage); false for
--                                   a search typed with g/, a sender's list, the piles themselves ('feed',
--                                   'paper'), another mailbox and a task list (is:flagged)
local M = {}

function M.split(views)
  local filters, rest = {}, {}
  for _, v in ipairs(views or {}) do
    if type(v) == 'table' then table.insert(v[3] == '*' and filters or rest, v) end
  end
  return filters, rest
end

function M.words(search)
  local out, cur, quoted = {}, '', false
  for ch in (search or ''):gmatch('.') do
    if ch == '"' then quoted = not quoted end
    if ch:match('%s') and not quoted then
      if cur ~= '' then table.insert(out, cur) end
      cur = ''
    else
      cur = cur .. ch
    end
  end
  if cur ~= '' then table.insert(out, cur) end
  return out
end

-- has_or(words): whether the words join with `or` (himalaya's search, pimdir SEARCH §8, ANDs words by default)
local function has_or(words)
  for _, w in ipairs(words) do
    if w:lower() == 'or' then return true end
  end
  return false
end

function M.compose(search, terms)
  local base = M.words(search)
  local have, out = {}, {}
  for _, w in ipairs(base) do have[w:lower()] = true end
  if #base > 0 then table.insert(out, has_or(base) and ('(' .. table.concat(base, ' ') .. ')') or table.concat(base, ' ')) end
  for _, t in ipairs(terms or {}) do
    local words = M.words(t)
    if has_or(words) then
      -- a filter of alternatives is one unit: in ( ), added unless the search holds it whole
      local whole = '(' .. table.concat(words, ' ') .. ')'
      if not have[whole:lower()] then
        table.insert(out, whole)
        have[whole:lower()] = true
      end
    else
      for _, w in ipairs(words) do
        if not have[w:lower()] then
          table.insert(out, w)
          have[w:lower()] = true
        end
      end
    end
  end
  return #out > 0 and table.concat(out, ' ') or nil
end

function M.stamp(iso)
  local y, mo, d, h, mi, s, rest = (iso or ''):match('^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)(.*)$')
  if not y then return nil end
  local sign, oh, om = rest:match('([+-])(%d%d):?(%d%d)')
  local offset = sign and (sign == '-' and -1 or 1) * (tonumber(oh) * 3600 + tonumber(om) * 60) or 0
  local now = os.time()
  local local_offset = now - os.time(os.date('!*t', now))
  return os.time({ year = y, month = mo, day = d, hour = h, min = mi, sec = s }) + local_offset - offset
end

local function flagged(env, name)
  for _, f in ipairs(env.flags or {}) do
    if f.iana == name then return true end
  end
  return false
end

-- since(amount, unit, now): the time amount units before now (date:3d, 2w, 1mo, 1y, 5h, 30min), nil for a unit
-- himalaya doesn't have; months and years by the calendar, the rest as fixed lengths
local seconds = { min = 60, h = 3600, d = 86400, w = 7 * 86400 }
local function since(amount, unit, now)
  if seconds[unit] then return now - amount * seconds[unit] end
  if unit == 'mo' or unit == 'y' then
    local t = os.date('*t', now)
    if unit == 'mo' then t.month = t.month - amount else t.year = t.year - amount end
    return os.time(t)
  end
end

-- term(word, env, now): one word tested on an envelope: the flags (is:unread, is:read, is:flagged, is:answered,
-- is:draft), has:attachment when the envelope says (himalaya's listing leaves it out unless asked with
-- --has-attachment, which nvim doesn't), and date: as an amount back from now, today, yesterday, a day, a month
-- or a year (local time; the envelope's date is the Date: header, which Gmail's search doesn't compare). nil for
-- anything else: words, from:, subject:, tag:, a range, `or`, `not`, ( ).
local function term(word, env, now)
  local w = word:lower()
  if w == 'is:unread' then return not flagged(env, 'seen') end
  if w == 'is:read' then return flagged(env, 'seen') end
  if w == 'is:flagged' then return flagged(env, 'flagged') end
  if w == 'is:answered' then return flagged(env, 'answered') end
  if w == 'is:draft' then return flagged(env, 'draft') end
  if w == 'has:attachment' then
    if env.hasAttachment == nil then return nil end
    return env.hasAttachment == true
  end
  local value = w:match('^date:(.+)$')
  if not value then return nil end
  local t = M.stamp(env.date)
  if not t then return nil end
  local amount, unit = value:match('^(%d+)(%a+)$')
  if amount then
    local from = since(tonumber(amount), unit, now)
    if not from then return nil end
    return t >= from
  end
  local day = os.date('%Y-%m-%d', t)
  if value == 'today' then return day == os.date('%Y-%m-%d', now) end
  if value == 'yesterday' then
    local y = os.date('*t', now)
    y.day = y.day - 1
    return day == os.date('%Y-%m-%d', os.time(y))
  end
  if value:match('^%d%d%d%d$') or value:match('^%d%d%d%d%-%d%d$') or value:match('^%d%d%d%d%-%d%d%-%d%d$') then
    return day:sub(1, #value) == value
  end
  return nil
end

-- testable(search): whether every word is of a kind term() reads (an envelope may still lack the field: then
-- test gives nil for it)
local kinds = { ['is:unread'] = true, ['is:read'] = true, ['is:flagged'] = true, ['is:answered'] = true,
  ['is:draft'] = true, ['has:attachment'] = true }
function M.testable(search)
  for _, word in ipairs(M.words(search)) do
    local w = word:gsub('^%-(.)', '%1'):lower()
    if not (kinds[w] or w:match('^date:%d+%a+$') or w == 'date:today' or w == 'date:yesterday' or
        w:match('^date:%d%d%d%d$') or w:match('^date:%d%d%d%d%-%d%d$') or w:match('^date:%d%d%d%d%-%d%d%-%d%d$')) then
      return false
    end
  end
  return true
end

-- test(search, env, now): every word must hold (a word starting with - must not); nil as soon as one word can't
-- be tested, whatever the others say, since a count from part of a search would look like the whole
function M.test(search, env, now)
  local result = true
  for _, word in ipairs(M.words(search)) do
    local negated = word:sub(1, 1) == '-' and #word > 1
    local r = term(negated and word:sub(2) or word, env, now)
    if r == nil then return nil end
    if negated then r = not r end
    result = result and r
  end
  return result
end

function M.keep(envs, searches, now)
  for _, s in ipairs(searches or {}) do
    if not M.testable(s) then return nil end
  end
  local out = {}
  for _, env in ipairs(envs or {}) do
    local all = true
    for _, s in ipairs(searches or {}) do
      local r = M.test(s, env, now)
      if r == nil then return nil end
      all = all and r
    end
    if all then table.insert(out, env) end
  end
  return out
end

function M.sets_aside(place)
  if not place.inbox or place.kind == 'sender' or place.kind == 'feed' or place.kind == 'paper' then return false end
  if (place.query or ''):match('is:flagged') then return false end
  return place.query == nil or place.query == place.view
end

return M
