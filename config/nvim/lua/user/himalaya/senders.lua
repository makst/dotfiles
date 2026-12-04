-- Who sent a mail and what kind of mail it is, read from himalaya's envelopes alone (sender, subject, date,
-- flags): pure functions, no himalaya call, no buffer. Used by user/himalaya/mail (a list's rows and folded
-- runs, the sidebar's Senders section, a sender's list grouped by kind) and checks/nvim.lua (senders); relies
-- on user/messages/look for a person's short name.
--
--   senders.has_flag(env, flag)   whether the envelope has the flag (its iana name: seen, flagged, …)
--   senders.automated(email)      true for an address that only sends (no-reply, notifications, alerts, …)
--   senders.clean_name(name)      a sender's name without " via <group>", quotes and a bracket at its end
--   senders.address(a)            one address as a header holds it: Name <ada@example.com>
--   senders.person(name, email)   whether the name is a person's rather than a company's or a product's
--   senders.sender_name(a)        an address ({ name, email }) as a list's row names it: Ada L., Northwind
--                                 Traders, Example (service@example.com)
--   senders.subject_key(subject)  the subject lower case without Re:, Fwd: … marks, and whether it had one
--   senders.run_subject(envs)     one subject for several mails: "Your invoice … is ready"
--   senders.tally(envelopes)      one entry per sender, { { email, name, total, unread, first } }: email the
--                                 address lower case, name its newest mail's sender_name, unread the mails
--                                 without the seen flag, first the place of its newest mail in the list given
--                                 (1 is the newest of all; the sidebar's `newest` order); most mails first (who
--                                 fills the inbox), then most unread, then by name
--   senders.facts(envelopes)      what the sidebar keeps of each mail for its Senders: the sender, date, flags
--                                 and attachment, enough for tally and for user/himalaya/filters to test a
--                                 filter on (no subject, no recipients)
--   senders.types(envelopes)      one sender's envelopes (newest first) put in groups by the kind of mail they
--                                 are, in place; returns { { label, from, to } } (indexes). See types below.
local M = {}

local look = require('user.messages.look')

function M.has_flag(env, flag)
  for _, f in ipairs(env.flags or {}) do
    if f.iana == flag then return true end
  end
  return false
end

-- automated(email): true for an address that only sends (no-reply, notifications, mailer-daemon, a calendar's
-- notification, a service's or newsletter's sender): the part before the @ holds one of those words as a whole,
-- with prefixes or suffixes after - . _ or + (no-reply-aws, calendar-notification, donotreply)
function M.automated(email)
  local local_part = (email or ''):match('^([^@]+)@')
  if not local_part then return false end
  local text = '-' .. local_part:lower():gsub('[._+]', '-') .. '-'
  for _, pattern in ipairs({ '%-no%-?reply%-', '%-do%-?not%-?reply%-', '%-notifications?%-', '%-mailer%-?daemon%-',
    '%-service%-', '%-alerts?%-', '%-newsletters?%-', '%-digest%-', '%-updates?%-', '%-bounces?%-' }) do
    if text:find(pattern) then return true end
  end
  return false
end

-- clean_name(name): a sender's name without what mail programs wrap it in: Google Groups' " via <group>", quotes
-- around it and a bracket at its end ("'App Store Connect' via AppStore" is App Store Connect)
function M.clean_name(name)
  local out = vim.trim(name or ''):gsub('%s+via%s.*$', '')
  out = vim.trim(out):gsub('^[\'"]+', ''):gsub('[\'"]+$', '')
  local bare = vim.trim((out:gsub('%s*%b()%s*$', '')))
  return bare ~= '' and bare or vim.trim(out)
end

-- address(a): one address as it goes in a To:, Cc: or Bcc: header: Name <ada@example.com>, the name quoted where it
-- holds a , ; " < > or @, and the bare address without a name
function M.address(a)
  if not a.name or a.name == '' then return a.email end
  local name = a.name:find('[,;"<>@]') and ('"' .. a.name:gsub('"', '\\"') .. '"') or a.name
  return name .. ' <' .. a.email .. '>'
end

-- person(name, email): whether the name is a person's rather than a company's or a product's: two to four words
-- of letters, none of them a word companies sign with (Stripe Support, Northwind Team, App Store Connect), and
-- either one of them is in the address before the @ (ada.lindqvist@…, alindqvist@…) or each is written as a
-- name is (Ada Lindqvist, not IT Administrator). A name it takes for a company's is shown whole, which is never
-- wrong; a company it takes for a person (Northwind Berlin: Northwind B.) still reads.
local signs = {}
for word in ('the support team service services customer customers administrator admin notifications notification ' ..
  'store connect council group sales billing security news newsletter info office payroll accounts account mail ' ..
  'press legal help community club inc ltd gmbh llc bv ag se app apps cloud bot alerts updates'):gmatch('%S+') do
  signs[word] = true
end
function M.person(name, email)
  local words = vim.split(name, '%s+')
  if #words < 2 or #words > 4 or M.automated(email) then return false end
  local written = true
  for _, w in ipairs(words) do
    if not w:match("^[%a\128-\255][%a\128-\255.'%-]*,?$") or signs[vim.fn.tolower(w)] then return false end
    written = written and w:match("^[%u\128-\255][%l\128-\255.'%-]+,?$") ~= nil
  end
  if written then return true end
  -- a part of the address is one of the words, alone or with an initial or two, not inside a longer word
  local parts = vim.split(((email or ''):match('^([^@]+)@') or ''):lower(), '[._+-]')
  for _, w in ipairs(words) do
    local word = vim.fn.tolower(w):gsub('[.,]', '')
    for _, part in ipairs(parts) do
      local from, to = part:find(word, 1, true)
      if #word >= 3 and from and (from == 1 or to == #part) and #part - #word <= 2 then return true end
    end
  end
  return false
end

-- sender_name(a): an address as a list's row names it: a person as Slack's list does (look.short: Penelope C.),
-- a company or product whole (Northwind Traders Council; fit cuts it), and an address without a name by its
-- handle (ada.lindqvist: Ada L.) or, when it only sends, by where it is from (service@example.com: Example)
function M.sender_name(a)
  if not a then return '' end
  local name = M.clean_name(a.name)
  if name ~= '' and name ~= a.email then return M.person(name, a.email) and look.short(name) or name end
  local local_part, domain = (a.email or ''):match('^([^@]+)@(.+)$')
  if not local_part then return a.email or '' end
  if not M.automated(a.email) then return look.short(local_part) end
  local parts = vim.split(domain, '.', { plain = true })
  local label = parts[#parts - 1] or parts[1]
  if #parts >= 3 and vim.tbl_contains({ 'co', 'com', 'org', 'ac', 'gov' }, label) then label = parts[#parts - 2] end
  return label:sub(1, 1):upper() .. label:sub(2)
end

-- subject_key(subject): the subject without its reply and forward marks (Re:, AW:, Sv:, Fwd: …), lower case,
-- and whether it had one
local reply_marks = { re = true, aw = true, sv = true, fw = true, fwd = true, wg = true, antw = true, tr = true, rv = true }
function M.subject_key(subject)
  local s, reply = vim.trim((subject or ''):lower():gsub('%s+', ' ')), false
  while true do
    local mark, rest = s:match('^(%a+):%s*(.*)$')
    if not (mark and reply_marks[mark]) then break end
    s, reply = rest, true
  end
  return s, reply
end

-- run_subject(envs): one subject for a run of mails from one sender: the words they all start and end with
-- around a … ("Your invoice … is ready"), the newest's when they share fewer than two
function M.run_subject(envs)
  local split = {}
  for i, e in ipairs(envs) do split[i] = vim.split(vim.trim(((e.subject or ''):gsub('%s+', ' '))), ' ') end
  local first = split[1]
  local function same(get)
    local word = get(first)
    if not word then return false end
    for i = 2, #split do
      if get(split[i]) ~= word then return false end
    end
    return true
  end
  local pre = 0
  while same(function(w) return w[pre + 1] end) do pre = pre + 1 end
  local whole = true
  for i = 2, #split do whole = whole and #split[i] == #first end
  if pre == #first and whole then return envs[1].subject or '' end
  local suf = 0
  while same(function(w) return #w - suf > pre and w[#w - suf] or nil end) do suf = suf + 1 end
  if pre + suf < 2 then return envs[1].subject or '' end
  local head = table.concat(vim.list_slice(first, 1, pre), ' ')
  local tail = table.concat(vim.list_slice(first, #first - suf + 1, #first), ' ')
  return vim.trim(head .. ' … ' .. tail)
end

-- tally(envelopes): the senders of the envelopes (see the top comment); a mail without a sender is left out
function M.tally(envelopes)
  local by, out = {}, {}
  for place, env in ipairs(envelopes or {}) do
    local from = env.from and env.from[1]
    local email = from and from.email and from.email:lower()
    if email and email ~= '' then
      local s = by[email]
      if not s then
        -- the first mail met is the newest: himalaya lists newest first
        s = { email = email, name = M.sender_name(from), total = 0, unread = 0, first = place }
        by[email] = s
        table.insert(out, s)
      end
      s.total = s.total + 1
      if not M.has_flag(env, 'seen') then s.unread = s.unread + 1 end
    end
  end
  table.sort(out, function(a, b)
    if a.total ~= b.total then return a.total > b.total end
    if a.unread ~= b.unread then return a.unread > b.unread end
    if a.name:lower() ~= b.name:lower() then return a.name:lower() < b.name:lower() end
    return a.email < b.email
  end)
  return out
end

-- facts(envelopes): each envelope cut down to { from = { { name, email } }, date, flags = { { iana } },
-- hasAttachment }, in the order given
function M.facts(envelopes)
  local out = {}
  for _, env in ipairs(envelopes or {}) do
    local from = env.from and env.from[1]
    local flags = {}
    for _, f in ipairs(env.flags or {}) do
      if f.iana then table.insert(flags, { iana = f.iana }) end
    end
    table.insert(out, { from = from and { { name = from.name, email = from.email } } or nil, date = env.date,
      flags = flags, hasAttachment = env.hasAttachment })
  end
  return out
end

-- unmarked(subject): the subject on one line without its reply and forward marks, in its own case
local function unmarked(subject)
  local s = vim.trim((subject or ''):gsub('%s+', ' '))
  while true do
    local mark, rest = s:match('^(%a+):%s*(.*)$')
    if not (mark and reply_marks[mark:lower()]) then break end
    s = rest
  end
  return s
end

-- tag_of(subject): the last of the tags in brackets the subject starts with that hold only words ("[Reminder]
-- [Action Required] Review …" is Action Required); nil without one. A bracket with a digit, / @ # or : in it is
-- an id (a repository, a ticket), not a tag.
local function tag_of(subject)
  local s, tag = unmarked(subject), nil
  while true do
    local inner, rest = s:match('^%[([^%]]*)%]%s*(.*)$')
    if not inner then break end
    if inner:match('^[%a\128-\255][%a\128-\255 \'%-]*$') then tag = vim.trim(inner) end
    s = rest
  end
  return tag
end

-- shape(subject): the subject's words as its kind reads, in their own case: no reply marks, and each part that
-- changes from one mail of a kind to the next (a word holding a digit, an address, a link, quoted text, a part
-- in brackets or parentheses) as one …; a run of them is one … ("Invoice … for …", "… Build failed: …")
local function shape(subject)
  local s = unmarked(subject)
  s = s:gsub('%b[]', ' … '):gsub('%b()', ' … '):gsub('%b{}', ' … '):gsub('%b<>', ' … ')
  s = s:gsub('"[^"]*"', ' … '):gsub('“[^”]*”', ' … '):gsub('„[^“”]*[“”]', ' … '):gsub('«[^»]*»', ' … ')
      :gsub('‘[^’]*’', ' … ')
  -- 'quoted' only after a space, so an apostrophe (it's, Ada's) stays
  s = (' ' .. s .. ' '):gsub(" '[^']+'([%s%p])", ' … %1')
  local words = {}
  for w in s:gmatch('%S+') do
    if w ~= '…' and (w:find('%d') or w:find('@') or w:find('://') or w:lower():find('^www%.')) then
      w = w:match(':$') and '…:' or '…'
    end
    -- a … next to a … is one
    local last = words[#words]
    if not (last and last:match('^…') and w:match('^…')) then
      table.insert(words, w)
    elseif w == '…:' then
      words[#words] = '…:'
    end
  end
  -- a … at the start says nothing of the kind
  while words[1] and words[1]:match('^…') do table.remove(words, 1) end
  return words
end

-- kind_of(subject, tag, whole): a mail's kind as a key (lower case) and as a label (its own case): the tag when
-- one is given (tag_of), else, of its shape, the words before its first colon when there are one to four of
-- them (Run failed: …), else all of them (whole: a person's subject, so a thread or a numbered series) or the
-- first two (Your invoice …)
local function kind_of(subject, tag, whole)
  if tag then return tag:lower(), tag end
  local words = shape(subject)
  local picked
  for i, w in ipairs(words) do
    if w:match(':$') then
      if i <= 4 and w ~= '…:' then
        picked = vim.list_slice(words, 1, i)
        picked[i] = w:sub(1, -2)
      end
      break
    end
  end
  picked = picked or (whole and words or vim.list_slice(words, 1, 2))
  local label = vim.trim(table.concat(picked, ' '))
  return label:lower(), label
end

-- told(text): how many of the text's words say something (a … doesn't)
local function told(text)
  local n = 0
  for w in text:gmatch('%S+') do
    if w ~= '…' then n = n + 1 end
  end
  return n
end

-- cut(text, n): text cut at a word to about n characters, with … where it was cut
local function cut(text, n)
  if vim.fn.strchars(text) <= n then return text end
  local short = vim.fn.strcharpart(text, 0, n)
  return (short:gsub('%s+%S*$', '')) .. ' …'
end

-- types(envelopes): one sender's mails grouped by kind, for a list of what that sender sent. The envelopes come
-- newest first and are reordered in place; returns the groups, { { label, from, to } }, indexes into them.
-- A mail's kind is read from its subject's shape (kind_of), digits, ids, addresses, links and quoted parts left
-- out, the first of these that it has:
--   1. a tag in brackets at its start ([Action Required]), unless every mail of the sender starts with the same
--      one, which then says nothing
--   2. the one to four words before a colon: "Run failed: deploy on main (4f2c1d)" is Run failed
--   3. a person's mail (person(): a person's name, an address that doesn't only send): the whole subject, so a
--      thread (Re: …) or a numbered series (Daily report …) is one kind; anyone else's: its first two words,
--      "Your invoice 2026-114 is ready" is Your invoice
-- A group's label is that kind, or what its mails' subjects share (run_subject: "Your invoice … is ready") when
-- that says at least two words more; cut to about 60 characters. A kind with one mail joins the last group,
-- 'other'. The groups come in the order of their newest mail, other last; a group's mails newest first. When
-- every mail is in other, there is one group without a label (the list then draws no heading).
function M.types(envelopes)
  if #envelopes == 0 then return {} end
  local from = envelopes[1].from and envelopes[1].from[1] or {}
  local whole = M.person(M.clean_name(from.name), from.email)
  local tags, one_tag = {}, true
  for i, env in ipairs(envelopes) do
    tags[i] = tag_of(env.subject)
    one_tag = one_tag and tags[i] ~= nil and tags[i]:lower() == tags[1]:lower()
  end
  local groups, of = {}, {}
  for i, env in ipairs(envelopes) do
    local key, label = kind_of(env.subject, not one_tag and tags[i] or nil, whole)
    local g = of[key]
    if not g then
      g = { label = label, envs = {} }
      of[key] = g
      table.insert(groups, g)
    end
    table.insert(g.envs, env)
  end
  local out, other = {}, {}
  for _, g in ipairs(groups) do
    if #g.envs == 1 then
      table.insert(other, g.envs[1])
    else
      -- run_subject gives the newest's subject when they share too little, or all have it
      local shared, same = M.run_subject(g.envs), true
      for _, env in ipairs(g.envs) do same = same and env.subject == g.envs[1].subject end
      local label = g.label
      if (same or shared ~= (g.envs[1].subject or '')) and told(shared) >= told(label) + 2 then
        label = unmarked(shared)
      end
      table.insert(out, { label = cut(label ~= '' and label or '(no subject)', 60), envs = g.envs })
    end
  end
  if #other > 0 then table.insert(out, { label = #out > 0 and 'other' or nil, envs = other }) end
  local i, result = 0, {}
  for _, g in ipairs(out) do
    local first = i + 1
    for _, env in ipairs(g.envs) do
      i = i + 1
      envelopes[i] = env
    end
    table.insert(result, { label = g.label, from = first, to = i })
  end
  return result
end

return M
