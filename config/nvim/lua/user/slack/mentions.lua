-- Mentions in a message you write: pure text functions, no slackcli call, no buffer. Used by user/slack/chat (the
-- write buffer: :w turns what you typed into Slack's markup, E turns it back to text) and checks/nvim.lua
-- (mentions). slackcli sends the text as it is (its help says nothing of resolving names), so `@ada` would reach
-- Slack as plain text and notify no one; Slack wants <@U…> for a person, <#C…> for a channel and <!here> for the
-- notice words.
--
--   mentions.to_slack(text, people, channels)  text with @handle, @Full Name, @FirstName (when only one person
--                                              has it), @here / @channel / @everyone and #channel as Slack's
--                                              markup, and the words that matched nobody (or several people) as
--                                              a list, left as text: text, { '@zed', '#nowhere' }. Code
--                                              (`…` and ```…```), Slack's own <…> and an @ or # after a word
--                                              character (ada@example.com, a link's #fragment) are left alone.
--   mentions.to_text(text, people, channels)   the other way, for editing a sent message: <@U…> as @handle,
--                                              <#C…|name> as #name, <!here> as @here
--
-- people: { { id, name (the handle), real_name } }, channels: { { id, name } } with name without the #.
local M = {}

-- the characters a name or handle may hold (letters of any alphabet: bytes of multibyte characters count)
local WORD = '[%w_\128-\255]'
local TAIL = '[%w_.%-\128-\255]'

-- segments(text): the text cut into { { raw = true|false, text } }: raw for code, a code block and Slack's <…>
-- markup, which nothing inside is converted
local function segments(text)
  local out, pos = {}, 1
  while pos <= #text do
    local best_a, best_b
    for _, pattern in ipairs({ '```.-```', '`[^`\n]+`', '<[^>\n]*>' }) do
      local a, b = text:find(pattern, pos)
      if a and (not best_a or a < best_a) then best_a, best_b = a, b end
    end
    if not best_a then
      table.insert(out, { raw = false, text = text:sub(pos) })
      break
    end
    if best_a > pos then table.insert(out, { raw = false, text = text:sub(pos, best_a - 1) }) end
    table.insert(out, { raw = true, text = text:sub(best_a, best_b) })
    pos = best_b + 1
  end
  return out
end

-- trimmed(word): a name followed by sentence punctuation (ada. or ada-) without it
local function trimmed(word) return (word:gsub('[.%-]+$', '')) end

-- first_word(name): the first word of a real name, lower case
local function first_word(name) return (name:match('^' .. WORD .. '+') or ''):lower() end

-- person(text, people): the person an @ at the start of text names, as person, length (of the words used, after
-- the @); or nil, nil, true when several people fit. Tried in this order: a handle, a full name, a first name
-- only one person has.
local function person(text, people)
  local word = trimmed(text:match('^' .. TAIL .. '+') or '')
  if word == '' then return nil end
  local lower = word:lower()
  -- a full name: the longest one that the text starts with, and ends there (before a handle, so that @Bo Nyström
  -- is Bo Nyström even though bo is a handle)
  local best, best_len, tie = nil, 0, false
  for _, p in ipairs(people) do
    local rn = p.real_name or ''
    if rn:find('%s') and text:sub(1, #rn):lower() == rn:lower() and not text:sub(#rn + 1, #rn + 1):match(WORD) then
      if #rn > best_len then
        best, best_len, tie = p, #rn, false
      elseif #rn == best_len and best and best.id ~= p.id then
        tie = true
      end
    end
  end
  if best and not tie then return best, best_len end
  if best then return nil, nil, true end
  for _, p in ipairs(people) do
    if (p.name or ''):lower() == lower then return p, #word end
  end
  local only, count = nil, 0
  for _, p in ipairs(people) do
    if first_word(p.real_name or '') == lower then only, count = p, count + 1 end
  end
  if count == 1 then return only, #word end
  return nil, nil, count > 1
end

local notices = { here = true, channel = true, everyone = true }

-- convert(text, people, channels, missed): one stretch of plain text converted; missed collects what matched nobody
local function convert(text, people, channels, missed)
  local out, i = {}, 1
  while i <= #text do
    local a = text:find('[@#]', i)
    if not a then break end
    local sign = text:sub(a, a)
    local before = a > 1 and text:sub(a - 1, a - 1) or ''
    local rest = text:sub(a + 1)
    local word = rest:match('^' .. TAIL .. '+') or ''
    local starts_a_name = word:match('^[%a\128-\255]') ~= nil
    if before:match('[%w_/\\&]') or not starts_a_name then
      table.insert(out, text:sub(i, a))
      i = a + 1
    elseif sign == '@' then
      local notice = trimmed(word):lower()
      local p, len, ambiguous = person(rest, people)
      if notices[notice] and not p then
        table.insert(out, text:sub(i, a - 1) .. '<!' .. notice .. '>')
        i = a + 1 + #notice
      elseif p then
        table.insert(out, text:sub(i, a - 1) .. '<@' .. p.id .. '>')
        i = a + 1 + len
      else
        table.insert(missed, '@' .. trimmed(word) .. (ambiguous and ' (more than one)' or ''))
        table.insert(out, text:sub(i, a + #trimmed(word)))
        i = a + 1 + #trimmed(word)
      end
    else
      local name, found = trimmed(word), nil
      for _, c in ipairs(channels) do
        if (c.name or ''):lower() == name:lower() then found = c end
      end
      if found then
        table.insert(out, text:sub(i, a - 1) .. '<#' .. found.id .. '>')
      else
        table.insert(missed, '#' .. name)
        table.insert(out, text:sub(i, a + #name))
      end
      i = a + 1 + #name
    end
  end
  table.insert(out, text:sub(i))
  return table.concat(out)
end

function M.to_slack(text, people, channels)
  local missed, out = {}, {}
  for _, seg in ipairs(segments(text or '')) do
    table.insert(out, seg.raw and seg.text or convert(seg.text, people or {}, channels or {}, missed))
  end
  return table.concat(out), missed
end

function M.to_text(text, people, channels)
  local handle, chan = {}, {}
  for _, p in ipairs(people or {}) do handle[p.id] = p.name or p.real_name end
  for _, c in ipairs(channels or {}) do chan[c.id] = c.name end
  text = (text or ''):gsub('<@([%w]+)|?[^>]*>', function(id)
    return handle[id] and ('@' .. handle[id]) or nil
  end):gsub('<#([%w]+)|?([^>]*)>', function(id, label)
    local name = chan[id] or (label ~= '' and label or nil)
    return name and ('#' .. name) or nil
  end):gsub('<!(%a+)|?[^>]*>', function(word)
    return notices[word] and ('@' .. word) or nil
  end)
  return text
end

return M
