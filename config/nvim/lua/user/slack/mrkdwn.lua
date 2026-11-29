-- Slack's mrkdwn as styled text, for the reader and the list (user/slack/chat), which lay it out with
-- user/messages/wrap. The markup is drawn, not shown: *bold*, _italic_, ~struck~ and `code` become highlights
-- (SlackBold, SlackItalic, SlackStrike, SlackCode, set in user/slack/config) and their marks go.
--
--   mrkdwn.LINK, mrkdwn.MENTION
--                        how chat writes a link and a mention into the text before handing it here, so they
--                        survive as one piece: LINK.open .. label .. LINK.mid .. url .. LINK.close, and
--                        MENTION.open .. '@name' .. MENTION.close (control characters, never in Slack's text)
--   mrkdwn.spans(line[, hls])
--                        one line as { { text, hls = { group, … }, url } } for wrap.lines; hls: groups every span
--                        gets too (a quote's text)
--   mrkdwn.blocks(text)  the text's lines as { { kind = 'line' | 'quote' | 'code' | 'blank', text } }: a line
--                        starting with > is a quote (the > taken off), the lines between ``` are code (kept as
--                        they are), runs of blank lines are one
--   mrkdwn.hang(line)    the width of the marker a wrapped line goes on under: a bullet, a number (1.) or an
--                        emoji with the space after it, so the text after it lines up; 0 for none
local M = {}

M.LINK = { open = '\1', mid = '\2', close = '\3' }
M.MENTION = { open = '\4', close = '\5' }

local styles = { ['*'] = 'SlackBold', ['_'] = 'SlackItalic', ['~'] = 'SlackStrike' }

local function with(hls, group)
  local out = vim.list_extend({}, hls or {})
  table.insert(out, group)
  return out
end

-- inline(s, hls, out): s's spans appended to out, each with hls and the styles of the marks around it. A mark
-- opens after a start, space or punctuation and before a non-space, and closes after a non-space (Slack's own
-- rich text may close it inside a word: *Before you start: J*oin).
local function inline(s, hls, out)
  local from, i, n = 1, 1, #s
  local function flush(to)
    if to >= from then table.insert(out, { text = s:sub(from, to), hls = hls }) end
  end
  while i <= n do
    local c = s:sub(i, i)
    local skip
    if c == M.LINK.open then
      local mid = s:find(M.LINK.mid, i + 1, true)
      local close = mid and s:find(M.LINK.close, mid + 1, true)
      if close then
        flush(i - 1)
        table.insert(out, { text = s:sub(i + 1, mid - 1), hls = with(hls, 'SlackLink'), url = s:sub(mid + 1, close - 1) })
        skip = close
      end
    elseif c == M.MENTION.open then
      local close = s:find(M.MENTION.close, i + 1, true)
      if close then
        flush(i - 1)
        table.insert(out, { text = s:sub(i + 1, close - 1), hls = with(hls, 'SlackMention') })
        skip = close
      end
    elseif c == '`' then
      local close = s:find('`', i + 1, true)
      if close and close > i + 1 then
        flush(i - 1)
        table.insert(out, { text = s:sub(i + 1, close - 1), hls = with(hls, 'SlackCode') })
        skip = close
      end
    elseif styles[c] then
      local before, after = i > 1 and s:sub(i - 1, i - 1) or ' ', s:sub(i + 1, i + 1)
      if not before:match('%w') and after ~= '' and not after:match('%s') and after ~= c then
        local j = i + 1
        repeat
          j = s:find(c, j + 1, true)
        until not j or not s:sub(j - 1, j - 1):match('%s')
        if j then
          flush(i - 1)
          inline(s:sub(i + 1, j - 1), with(hls, styles[c]), out)
          skip = j
        end
      end
    end
    if skip then
      i, from = skip + 1, skip + 1
    else
      i = i + 1
    end
  end
  flush(n)
  return out
end

function M.spans(line, hls) return inline(line, hls or {}, {}) end

function M.blocks(text)
  local out = {}
  local function add(kind, t)
    if kind == 'blank' and (#out == 0 or out[#out].kind == 'blank') then return end
    table.insert(out, { kind = kind, text = t })
  end
  local i = 1
  while i <= #text do
    local s, e, code = text:find('```(.-)```', i)
    for _, l in ipairs(vim.split(text:sub(i, (s or #text + 1) - 1), '\n', { plain = true })) do
      l = l:gsub('%s+$', '')
      if l:match('^>') then
        add('quote', (l:gsub('^> ?', '')))
      elseif l == '' then
        add('blank')
      else
        add('line', l)
      end
    end
    if not s then break end
    for _, l in ipairs(vim.split((code:gsub('^\n', ''):gsub('\n$', '')), '\n', { plain = true })) do add('code', l) end
    i = e + 1
  end
  while #out > 0 and out[#out].kind == 'blank' do table.remove(out) end
  return out
end

function M.hang(line)
  local lead = line:match('^%s*[•◦▪%-%*]%s+') or line:match('^%s*%d+[.)]%s+')
  if not lead then
    -- an emoji (or another symbol) as a marker: three or four bytes, a variation selector maybe, then a space
    local word, space = line:match('^(%S+)(%s+)')
    if word and word:byte(1) >= 226 and vim.fn.strchars(word) <= 3 then lead = word .. space end
  end
  return lead and vim.fn.strdisplaywidth(lead) or 0
end

return M
