-- A mail's body as styled text, for mail's reader (user/himalaya/mail), which lays it out with user/messages/wrap
-- as Slack's reader lays out mrkdwn (user/slack/mrkdwn, the same shape). The body is the Markdown pandoc makes of
-- the HTML part (`-t gfm-raw_html --wrap=none`, so a paragraph is one line and a <br> a line ending in \), or a
-- plain-text part (or textutil's text of the HTML). The markup is drawn, not shown: **bold**, *italic*, ~~struck~~
-- and `code` become highlights (MessagesBold, MessagesItalic, MessagesStrike, MessagesCode, set in
-- user/messages/config), a link shows its label (MessagesLink) and keeps its address for gx, pandoc's backslash
-- escapes (\*, \[) are the character.
--
--   markdown.blocks(text[, plain])
--                        the text's lines as { { kind = 'line' | 'code' | 'rule' | 'head' | 'blank', text, quote,
--                        hls } }: quote true for a line of a quote (> taken off, nested quotes one level), code the
--                        lines of a fenced or indented code block (kept as they are), rule a horizontal rule, head
--                        the line above a quoted reply ("On Thu, 27 Nov 2026 at 18:02, Ada <a@x> wrote:") as
--                        "Ada wrote on Thu 27 Nov 18:02" (the line as it is when that can't be read), hls groups
--                        for the whole line (a heading's MessagesBold). A list's - * + become •, a numbered item
--                        keeps its number; runs of blank lines are one. Markdown (plain false): the lines of a
--                        paragraph are joined but where one ends in \ or two spaces (a hard break). plain: each
--                        line stays a line, as its writer broke it (signatures, addresses, hand-made tables),
--                        but one ending in a space (format=flowed) goes on into the next; no headings or
--                        indented code
--   markdown.spans(line[, hls, plain])
--                        one line as { { text, hls = { group, … }, url } } for wrap.lines; hls: groups every span
--                        gets too; plain: backslashes and & stay as they are
--   markdown.hang(line)  the width of a list item's marker with the space after it (user/messages/wrap's hang)
--   markdown.quoted(blocks)
--                        the parts of blocks (markdown.blocks) that quote an earlier mail, for the reader to fold:
--                        { [from] = to }, indexes of a run of quoted blocks that starts with who wrote it (a head,
--                        "On … wrote:") or that nothing but blank lines follows (a reply's quote at its end); a
--                        quote in the middle of a mail without a head (a line quoted to answer it) isn't one
--   markdown.first_line(blocks[, plain])
--                        the first line of a mail's own text (not quoted, not code), its markup drawn as plain
--                        text: what a folded mail of a thread shows under its sender; '' when there is none
local M = {}

M.hang = require('user.messages.wrap').hang

local function with(hls, ...)
  local out = vim.list_extend({}, hls or {})
  for _, g in ipairs({ ... }) do table.insert(out, g) end
  return out
end

local entities = { amp = '&', lt = '<', gt = '>', quot = '"', apos = "'", nbsp = '\194\160', ['#39'] = "'" }

-- unescape(s): pandoc's backslash escapes and the few entities it writes, as the characters
local function unescape(s)
  return (s:gsub('\\(%p)', '%1'):gsub('&(#?%w+);', function(e) return entities[e] end))
end

-- closing(s, i, close, open): the position of the close character that ends what opens just before i (nested
-- open … close pairs inside skipped, backslash-escaped ones too); nil when there is none
local function closing(s, i, close, open)
  local depth = 0
  while i <= #s do
    local c = s:sub(i, i)
    if c == '\\' then
      i = i + 1
    elseif c == open then
      depth = depth + 1
    elseif c == close then
      if depth == 0 then return i end
      depth = depth - 1
    end
    i = i + 1
  end
end

-- emphasis(s, i, c, k): where the run of k c's opening at i closes: a run of exactly k after a non-space (for _,
-- not before a letter), escapes and code skipped; nil when nothing closes it
local function emphasis(s, i, c, k)
  local j = i + k
  while j <= #s do
    local ch = s:sub(j, j)
    if ch == '\\' then
      j = j + 2
    elseif ch == '`' then
      local close = s:find('`', j + 1, true)
      j = (close or j) + 1
    elseif ch == c then
      local run = s:match('^' .. vim.pesc(c) .. '+', j)
      if #run == k and not s:sub(j - 1, j - 1):match('%s') and j > i + k and
          not (c == '_' and s:sub(j + k, j + k):match('[%w\128-\255]')) then
        return j
      end
      j = j + #run
    else
      j = j + 1
    end
  end
end

local styles = { { 'MessagesBold', 'MessagesItalic' }, { 'MessagesBold' }, { 'MessagesItalic' } }

-- inline(s, hls, url, out, plain): s's spans appended to out, each with hls (and url: a link's label) and the
-- styles of the marks around it
local function inline(s, hls, url, out, plain)
  local buf, i, n = {}, 1, #s
  local function flush()
    if #buf > 0 then table.insert(out, { text = table.concat(buf), hls = hls, url = url }) end
    buf = {}
  end
  local function link(label, dest, groups)
    flush()
    if label == '' then label = dest end
    inline(label, with(hls, unpack(groups)), url or dest, out, plain)
  end
  while i <= n do
    local c = s:sub(i, i)
    local done
    if c == '\\' and not plain and s:sub(i + 1, i + 1):match('%p') then
      table.insert(buf, s:sub(i + 1, i + 1))
      i, done = i + 2, true
    elseif c == '&' and not plain then
      local e = s:match('^&(#?%w+);', i)
      if e and entities[e] then
        table.insert(buf, entities[e])
        i, done = i + #e + 2, true
      end
    elseif c == '`' then
      local run = s:match('^`+', i)
      local close = s:find(run, i + #run, true)
      while close and s:sub(close + #run, close + #run) == '`' do close = s:find(run, close + #run + 1, true) end
      if close then
        flush()
        local code = s:sub(i + #run, close - 1):gsub('^ (.*) $', '%1')
        table.insert(out, { text = code, hls = with(hls, 'MessagesCode'), url = url })
        i, done = close + #run, true
      end
    elseif c == '[' or (c == '!' and s:sub(i + 1, i + 1) == '[') then
      local image = c == '!'
      local open = image and i + 1 or i
      local close = closing(s, open + 1, ']', '[')
      if close and s:sub(close + 1, close + 1) == '(' then
        local stop = closing(s, close + 2, ')', '(')
        if stop then
          local dest = vim.trim(s:sub(close + 2, stop - 1))
          dest = dest:match('^<(.-)>') or dest:match('^(%S+)') or ''
          local label = s:sub(open + 1, close - 1)
          if image then
            link('[image' .. (label ~= '' and ': ' .. label or '') .. ']', unescape(dest), { 'MessagesQuiet' })
          else
            link(label, unescape(dest), { 'MessagesLink' })
          end
          i, done = stop + 1, true
        end
      end
    elseif c == '<' then
      local inner = s:match('^<(%a[%w+.-]*:[^%s<>]+)>', i)
      local mail = not inner and s:match('^<([^%s<>@]+@[^%s<>@]+%.[^%s<>@]+)>', i)
      if inner or mail then
        flush()
        table.insert(out, { text = inner or mail, hls = with(hls, 'MessagesLink'), url = url or inner or ('mailto:' .. mail) })
        i, done = i + #(inner or mail) + 2, true
      end
    elseif (c == 'h' or c == 'H') and not url and (i == 1 or s:sub(i - 1, i - 1):match('[%s(]')) then
      local addr = s:match('^[Hh][Tt][Tt][Pp][Ss]?://[^%s<>]+', i)
      if addr then
        -- the punctuation after an address in a sentence isn't part of it (a ) only when it opened none)
        addr = addr:gsub('[.,;:!?\'"]+$', '')
        if addr:sub(-1) == ')' and not addr:find('(', 1, true) then addr = addr:sub(1, -2) end
        flush()
        table.insert(out, { text = addr, hls = with(hls, 'MessagesLink'), url = addr })
        i, done = i + #addr, true
      end
    elseif c == '*' or c == '_' or c == '~' then
      local run = s:match('^' .. vim.pesc(c) .. '+', i)
      local k = #run
      local before, after = i > 1 and s:sub(i - 1, i - 1) or ' ', s:sub(i + k, i + k)
      local fits = k <= 3 and (c ~= '~' or k == 2) and after ~= '' and not after:match('%s') and
          not (c == '_' and before:match('[%w\128-\255]'))
      local close = fits and emphasis(s, i, c, k)
      if close then
        flush()
        inline(s:sub(i + k, close - 1), with(hls, unpack(c == '~' and { 'MessagesStrike' } or styles[4 - k])), url, out,
          plain)
        i, done = close + k, true
      else
        table.insert(buf, run)
        i, done = i + k, true
      end
    end
    if not done then
      table.insert(buf, c)
      i = i + 1
    end
  end
  flush()
  return out
end

function M.spans(line, hls, plain) return inline(line, hls or {}, nil, {}, plain) end

local months = { jan = 1, feb = 2, mar = 3, ['m\195\164r'] = 3, apr = 4, may = 5, mai = 5, jun = 6, jul = 7,
  aug = 8, sep = 9, oct = 10, okt = 10, nov = 11, dec = 12, dez = 12 }

-- reply_head(line): "Ada wrote on Thu 27 Nov 18:02" for a reply's line above its quote ("On … Ada <a@x> wrote:",
-- Apple Mail's "On 27 Nov 2026, at 18:02, …", German "Am 27.11.2026 um 18:02 schrieb Ada <a@x>:"); nil when the
-- line isn't one; the line itself when its date or name can't be read
local function reply_head(line)
  local rest = line:match('^On (.+) wrote:$')
  local name
  if not rest then
    rest, name = line:match('^Am (.+) schrieb (.+):$')
    if not rest then return nil end
  end
  local lower = rest:lower()
  local d, mo, y
  local a, b, c = lower:match('(%d%d?)%.? ([%a\128-\255]+)%.?,? (%d%d%d%d)')
  if a then d, mo, y = a, months[b:sub(1, 3)] or months[b:sub(1, 4)], c end
  if not mo then
    a, b, c = lower:match('(%a+)%.? (%d%d?),? (%d%d%d%d)')
    if a then mo, d, y = months[a:sub(1, 3)], b, c end
  end
  if not mo then
    a, b, c = lower:match('(%d%d?)%.(%d%d?)%.(%d%d%d%d)')
    if a then d, mo, y = a, tonumber(b), c end
  end
  if not mo then
    a, b, c = lower:match('(%d%d%d%d)%-(%d%d)%-(%d%d)')
    if a then y, mo, d = a, tonumber(b), c end
  end
  local s, e, h, mi = rest:find('(%d%d?):(%d%d)')
  -- AM or PM after the time, as a word of its own (not the A of Ada)
  local ampm = e and rest:match('^%s*([AaPp]%.?[Mm]%.?)%f[%A]', e + 1)
  if ampm then e = select(2, rest:find('^%s*[AaPp]%.?[Mm]%.?', e + 1)) end
  name = name or (s and rest:sub(e + 1)) or ''
  name = vim.trim((name:gsub('^%s*,', ''):gsub('<[^>]*>', ''):gsub('"', '')))
  if name == '' then name = rest:match('<([^>]+)>') or '' end
  if name == '' then return line end
  local t
  if mo and h then
    h = tonumber(h)
    ampm = (ampm or ''):lower():gsub('%.', '')
    if ampm == 'pm' and h < 12 then h = h + 12 elseif ampm == 'am' and h == 12 then h = 0 end
    t = os.time({ year = tonumber(y), month = mo, day = tonumber(d), hour = h, min = tonumber(mi) })
  end
  return name .. ' wrote' .. (t and (' on ' .. require('user.messages.look').when(t, true)) or '')
end

function M.blocks(text, plain)
  local out = {}
  local function add(block)
    if block.kind == 'blank' and (#out == 0 or out[#out].kind == 'blank') then return end
    table.insert(out, block)
  end
  local lines = vim.split((text or ''):gsub('\r\n', '\n'), '\n', { plain = true })
  local i, in_list, joinable = 1, false, false
  while i <= #lines do
    local l = lines[i]
    local fence = l:match('^%s*(```+)') or l:match('^%s*(~~~+)')
    if fence and not plain then
      i = i + 1
      while i <= #lines and not lines[i]:match('^%s*' .. vim.pesc(fence)) do
        add({ kind = 'code', text = lines[i] })
        i = i + 1
      end
      i, joinable = i + 1, false
    elseif l:match('^ ? ? ?>') then
      -- a quote: its lines, one > off, laid out as text of their own (lists, code and an inner reply's head
      -- inside), then each marked as quoted
      local inner = {}
      while i <= #lines and lines[i]:match('^ ? ? ?>') do
        table.insert(inner, (lines[i]:gsub('^ ? ? ?> ?', '')))
        i = i + 1
      end
      for _, b in ipairs(M.blocks(table.concat(inner, '\n'), plain)) do
        b.quote = true
        add(b)
      end
      add({ kind = 'blank' })
      in_list, joinable = false, false
    elseif vim.trim(l) == '' then
      add({ kind = 'blank' })
      i, joinable = i + 1, false
    elseif l:match('^ ? ? ?[-*_]') and (l:gsub('%s', ''):match('^%-%-%-+$') or l:gsub('%s', ''):match('^%*%*%*+$') or
          l:gsub('%s', ''):match('^___+$')) then
      add({ kind = 'rule' })
      i, in_list, joinable = i + 1, false, false
    elseif not plain and l:match('^#+%s') and #l:match('^#+') <= 6 then
      add({ kind = 'line', text = vim.trim((l:gsub('^#+%s+', ''):gsub('%s+#+%s*$', ''))), hls = { 'MessagesBold' } })
      i, in_list, joinable = i + 1, false, false
    elseif not plain and not in_list and l:match('^    ') and (#out == 0 or out[#out].kind == 'blank' or
          out[#out].kind == 'code') then
      add({ kind = 'code', text = l:sub(5) })
      i, joinable = i + 1, false
    else
      local pad, mark, rest = l:match('^(%s*)([-*+])%s+(.*)$')
      if mark then
        l = pad .. '• ' .. rest
      else
        pad, mark, rest = l:match('^(%s*)(%d+[.)])%s+(.*)$')
        if mark then l = pad .. mark .. ' ' .. rest end
      end
      if mark then
        in_list = true
      elseif not l:match('^%s') then
        in_list = false
      end
      local hard = plain and not l:match('[^ ] $') or (not plain and (l:match('\\$') or l:match('  $')))
      if plain and l == '-- ' then hard = true end
      local line = l:gsub('\\$', ''):gsub('%s+$', '')
      local last = out[#out]
      if joinable and not mark and last and last.kind == 'line' and not last.hls then
        last.text = last.text .. ' ' .. line:gsub('^%s+', '')
      else
        add({ kind = 'line', text = line })
      end
      joinable = not hard
      i = i + 1
    end
  end
  while #out > 0 and out[#out].kind == 'blank' do table.remove(out) end
  -- a reply's head: the line (or, broken in two, the two lines) above a quote, a blank between them dropped
  local k = 1
  while k <= #out do
    local b = out[k]
    if b.quote and not (out[k - 1] and out[k - 1].quote) then
      local above = k - 1
      if out[above] and out[above].kind == 'blank' then above = above - 1 end
      local prev = out[above]
      if prev and prev.kind == 'line' and not prev.quote then
        local text = plain and prev.text or unescape(prev.text)
        local head = reply_head(text)
        local two = out[above - 1]
        if not head and two and two.kind == 'line' and not two.quote then
          head = reply_head((plain and two.text or unescape(two.text)) .. ' ' .. text)
          if head then
            table.remove(out, above - 1)
            above, k = above - 1, k - 1
          end
        end
        if head then
          out[above] = { kind = 'head', text = head, quote = true }
          if above == k - 2 then
            table.remove(out, k - 1)
            k = k - 1
          end
        end
      end
    end
    k = k + 1
  end
  return out
end

function M.quoted(blocks)
  local runs, k = {}, 1
  while k <= #blocks do
    if blocks[k].quote then
      local j = k
      while blocks[j + 1] and blocks[j + 1].quote do j = j + 1 end
      local last = true
      for x = j + 1, #blocks do last = last and blocks[x].kind == 'blank' end
      if blocks[k].kind == 'head' or last then runs[k] = j end
      k = j + 1
    else
      k = k + 1
    end
  end
  return runs
end

function M.first_line(blocks, plain)
  for _, b in ipairs(blocks) do
    if b.kind == 'line' and not b.quote then
      local out = {}
      for _, s in ipairs(M.spans(b.text, nil, plain)) do table.insert(out, s.text) end
      local line = vim.trim((table.concat(out):gsub('%s+', ' ')))
      if line ~= '' then return line end
    end
  end
  return ''
end

return M
