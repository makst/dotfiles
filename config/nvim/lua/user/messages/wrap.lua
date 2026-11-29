-- Lays styled text out in lines of a given width, for the readers and lists of mail and Slack (user/slack/chat).
-- It wraps the text itself instead of leaving it to the window: nvim wraps a line by its full width, the hidden
-- part of concealed text (a link's address) included, so concealed Markdown breaks in odd places; and a quote's bar
-- or a list's indent is repeated on every line this way. It only computes lines: the caller writes them and sets
-- the highlights and keeps the links.
--
--   wrap.lines(spans, width[, first, rest])
--                        spans: { { text, hls = { group, … }, url = … }, … }, the text to lay out; first and rest:
--                        spans put before the first line and before each line after it (an indent, a quote's
--                        bar). Lines are broken at spaces (a word longer than a line is cut) to at most width
--                        display columns. Returns { { text, marks = { { from, to, group } }, links = { { from, to,
--                        url } } } }, from and to being byte columns; at least one line, the prefix alone for
--                        empty text.
--   wrap.width(text)     display columns of text (emoji take two)
--   wrap.hang(line)      the width of the marker a wrapped line goes on under: a bullet, a number (1.) or an
--                        emoji with the space after it, so the text after it lines up; 0 for none (the line's own
--                        indent counted in)
local M = {}

M.width = vim.fn.strdisplaywidth

-- words(spans): the spans cut at spaces: { { space = true, text, hls, url } | { pieces = { { text, hls, url } } } }; a
-- word may run over several spans (a link and the comma after it) and is never broken between them
local function words(spans)
  local out = {}
  for _, s in ipairs(spans) do
    for space, word in (s.text or ''):gsub('[\r\n\t]', ' '):gmatch('( *)([^ ]*)') do
      if space ~= '' then table.insert(out, { space = true, text = space, hls = s.hls, url = s.url }) end
      if word ~= '' then
        local last = out[#out]
        if not (last and last.pieces) then
          last = { pieces = {} }
          table.insert(out, last)
        end
        table.insert(last.pieces, { text = word, hls = s.hls, url = s.url })
      end
    end
  end
  return out
end

function M.lines(spans, width, first, rest)
  local out, cur = {}, nil
  local function append(tok)
    local from = #cur.text
    cur.text = cur.text .. tok.text
    for _, group in ipairs(tok.hls or {}) do table.insert(cur.marks, { from, #cur.text, group }) end
    if tok.url then table.insert(cur.links, { from, #cur.text, tok.url }) end
    cur.col = cur.col + M.width(tok.text)
  end
  local function start(prefix)
    cur = { text = '', marks = {}, links = {}, col = 0 }
    table.insert(out, cur)
    for _, p in ipairs(prefix or {}) do append(p) end
    cur.start = cur.col
  end
  start(first)
  local pending
  for _, word in ipairs(words(spans)) do
    if word.space then
      if cur.col > cur.start then pending = word end
    else
      local w = 0
      for _, p in ipairs(word.pieces) do w = w + M.width(p.text) end
      if cur.col > cur.start and cur.col + (pending and M.width(pending.text) or 0) + w > width then
        start(rest or first)
        pending = nil
      end
      if pending then append(pending) end
      pending = nil
      for _, p in ipairs(word.pieces) do
        -- a word longer than a whole line: cut where the line ends, as often as it takes
        for _, ch in ipairs(vim.fn.split(p.text, '\\zs')) do
          if cur.col + M.width(ch) > width and cur.col > cur.start then start(rest or first) end
          append({ text = ch, hls = p.hls, url = p.url })
        end
      end
    end
  end
  -- the marks and links of a word were added a character at a time: join the ones that touch
  for _, l in ipairs(out) do
    for _, key in ipairs({ 'marks', 'links' }) do
      local joined = {}
      for _, m in ipairs(l[key]) do
        local done
        for _, j in ipairs(joined) do
          if j[3] == m[3] and j[2] == m[1] then j[2], done = m[2], true break end
        end
        if not done then table.insert(joined, { m[1], m[2], m[3] }) end
      end
      l[key] = joined
    end
    l.col, l.start = nil, nil
  end
  return out
end

function M.hang(line)
  local lead = line:match('^%s*[•◦▪%-%*]%s+') or line:match('^%s*%d+[.)]%s+')
  if not lead then
    -- an emoji (or another symbol) as a marker: three or four bytes, a variation selector maybe, then a space
    local word, space = line:match('^(%S+)(%s+)')
    if word and word:byte(1) >= 226 and vim.fn.strchars(word) <= 3 then lead = word .. space end
  end
  return lead and M.width(lead) or 0
end

return M
