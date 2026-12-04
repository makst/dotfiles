-- Who sent a mail and what kind of mail it is, read from himalaya's envelopes alone (sender, subject, date,
-- flags): pure functions, no himalaya call, no buffer. Used by user/himalaya/mail (a list's rows and folded
-- runs, the sidebar's Senders section, a sender's list grouped by kind) and checks/nvim.lua (senders); relies
-- on user/messages/look for a person's short name.
--
--   senders.has_flag(env, flag)   whether the envelope has the flag (its iana name: seen, flagged, …)
--   senders.automated(email)      true for an address that only sends (no-reply, notifications, alerts,
--                                 billing, orders, news, …)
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
--   senders.facts(envelopes)      what the sidebar keeps of each mail for its Senders and Set aside: the id,
--                                 Message-ID, sender, To, subject, date, flags and attachment, enough for tally,
--                                 for kind, for user/himalaya/filters to test a filter on and for a Feed or
--                                 Paper trail list's rows (no Cc, no body)
--   senders.answers_you(envelope[, mine])
--                                 whether a mail answers you: it has an In-Reply-To, or its subject starts with a
--                                 reply mark (Re:, AW:, Antw:, Sv: …) and mine(address) is true for one of its To
--                                 addresses (mine is optional: without it only In-Reply-To counts)
--   senders.kind(envelope[, overrides[, mine]])
--                                 'paper' (receipts, invoices, orders, shipping, bookings, statements), 'feed'
--                                 (newsletters, digests, product news, marketing) or nil (people and alerts:
--                                 the inbox), from the envelope alone; overrides[address] ('feed', 'paper' or
--                                 'inbox': nil) wins over the rule, and a mail that answers you is never either
--                                 (a support agent's reply from service@). See kind below.
--   senders.load_kinds(path)      this Mac's mail-kinds file as { { address, kind } } (kind 'feed', 'paper' or
--                                 'inbox'), or nil and why. The file is read as data: loaded with an empty
--                                 environment, so it can build tables and nothing else (no os, io or vim: a
--                                 crafted address in it is never code); an entry that isn't two such strings is
--                                 skipped
--   senders.kinds_rewrite(lines, email, kind)
--                                 the file's lines with the address's lines taken out and, with kind, one put in
--                                 before the closing brace (written with %q, so a quote or backslash in the
--                                 address stays text); nil and why when no line is a closing brace
--   senders.by_sender(envelopes)  envelopes (newest first) put in groups by sender, in place, the sender with the
--                                 newest mail first; returns { { label, from, to } } (indexes), as types does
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
-- notification, a service's, shop's or newsletter's sender: billing, orders, news): the part before the @ holds
-- one of those words as a whole, with prefixes or suffixes after - . _ or + (no-reply-aws,
-- calendar-notification, donotreply)
function M.automated(email)
  local local_part = (email or ''):match('^([^@]+)@')
  if not local_part then return false end
  local text = '-' .. local_part:lower():gsub('[._+]', '-') .. '-'
  for _, pattern in ipairs({ '%-no%-?reply%-', '%-do%-?not%-?reply%-', '%-notifications?%-', '%-mailer%-?daemon%-',
    '%-service%-', '%-alerts?%-', '%-newsletters?%-', '%-digest%-', '%-updates?%-', '%-bounces?%-', '%-news%-',
    '%-billing%-', '%-invoices?%-', '%-receipts?%-', '%-orders?%-', '%-marketing%-' }) do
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

-- facts(envelopes): each envelope cut down to { id, messageId, from = { { name, email } }, to = { { name, email
-- } }, subject, date, flags = { { iana } }, hasAttachment }, in the order given
function M.facts(envelopes)
  local out = {}
  for _, env in ipairs(envelopes or {}) do
    local from = env.from and env.from[1]
    local flags, to = {}, {}
    for _, f in ipairs(env.flags or {}) do
      if f.iana then table.insert(flags, { iana = f.iana }) end
    end
    for _, a in ipairs(env.to or {}) do table.insert(to, { name = a.name, email = a.email }) end
    table.insert(out, { id = env.id, messageId = env.messageId, from = from and { { name = from.name, email = from.email } } or nil,
      to = to, subject = env.subject, date = env.date, flags = flags, hasAttachment = env.hasAttachment,
      inReplyTo = env.inReplyTo })
  end
  return out
end

-- kind(env[, overrides]): which pile a mail from a sender that only sends goes on, read from its sender and
-- subject (lower case, whole words; German and Dutch by stem, as they write compounds):
--   nil      a person's mail (not automated), or an alert: sign-in and security, a code or a link to verify,
--            a password, CI and monitoring failures, an outage, anything addressed to you as a person (mentioned
--            you, assigned, invited, shared with you, review requested, action required, a payment that failed)
--   'feed'   marketing first (a sale, % off, free shipping, order now: a shop's offer mentions orders too)
--   nil      then what is due (action required, overdue, expires), which an offer says too
--   'paper'  receipts, invoices, orders, shipping and delivery, payments and refunds, bookings and tickets,
--            statements, renewals, "your … is ready"; Rechnung, Bestellung, Lieferung, Zahlung, Kontoauszug,
--            Buchung; factuur, bestelling, betaling, levering, afschrift, boeking
--   'feed'   everything else automated: newsletters, digests, product news
-- overrides[address] (lower case; 'feed', 'paper' or 'inbox') wins over all of it: 'inbox' is nil. A mail that
-- answers you (answers_you) is nil whatever its sender, after the overrides: a reply from service@ is a person's.
local function words(list)
  local out = {}
  for w in list:gmatch('[^,]+') do table.insert(out, vim.trim(w)) end
  return out
end
local alert_words = words('security, sign-in, sign in, signed in, signin, log-in, log in, logged in, login, new device, ' ..
  'password, passcode, two-factor, 2fa, one-time, otp, verify, verification, verification code, security code, ' ..
  'confirm your email, confirm your account, confirm your address, code is, your code, failed, failure, failing, ' ..
  'broken, outage, incident, is down, went down, critical, degraded, firing, error, errors, mentioned you, ' ..
  'assigned, invited you, invitation, shared with you, shared a, requested your review, review requested, ' ..
  'commented, replied, sent you, asked you, tagged you, declined, unsuccessful, accepted:, declined:, tentative:, ' ..
  'updated invitation, suspicious, unusual')
-- what needs you unless it is an offer ("your offer expires tonight"): looked at after the marketing words
local due_words = words('action required, action needed, overdue, expires, expired, expiring')
local alert_stems = words('anmeld, sicherheit, passwort, bestätigungscode, fehlgeschlagen, inlog, beveiliging, ' ..
  'wachtwoord, verificatie, mislukt')
local feed_words = words('sale, discount, deal, deals, free shipping, order now, shop now, last chance, ' ..
  'black friday, cyber monday, limited time, offer, offers, new arrivals, save, coupon, angebot, rabatt, korting, ' ..
  'aanbieding')
local paper_words = words('receipt, receipts, invoice, invoices, order, orders, ordered, shipped, shipping, shipment, ' ..
  'delivered, delivery, dispatched, tracking, package, parcel, payment, payments, paid, refund, refunded, charge, ' ..
  'charged, billing, bill, statement, booking, booked, reservation, itinerary, ticket, tickets, e-ticket, ' ..
  'boarding pass, renewal, renews, renewed, purchase, purchased, transaction, subscription, tax')
local paper_stems = words('rechnung, bestell, lieferung, geliefert, zahlung, quittung, beleg, kontoauszug, buchung, ' ..
  'versand, gutschrift, erstattung, reservierung, factuur, bestelling, betaling, levering, bezorg, verzonden, ' ..
  'pakket, afschrift, boeking, reservering, terugbetaling, ontvangstbewijs')

-- said(s, list, whole): whether the lower-case text s holds one of list's phrases: as whole words (whole), else
-- anywhere (a stem inside a compound)
local function said(s, list, whole)
  for _, w in ipairs(list) do
    if whole then
      local from = 1
      while true do
        local a, b = s:find(w, from, true)
        if not a then break end
        local before, after = s:sub(a - 1, a - 1), s:sub(b + 1, b + 1)
        if not before:match('[%w\128-\255]') and not after:match('[%w\128-\255]') then return true end
        from = a + 1
      end
    elseif s:find(w, 1, true) then
      return true
    end
  end
  return false
end

function M.answers_you(env, mine)
  local r = env.inReplyTo
  if (type(r) == 'string' and r ~= '') or (type(r) == 'table' and #r > 0) then return true end
  local mark = (env.subject or ''):lower():match('^%s*(%a+):')
  if mine and mark and (mark == 're' or mark == 'aw' or mark == 'antw' or mark == 'sv' or mark == 'rv') then
    for _, a in ipairs(env.to or {}) do
      if mine(a) then return true end
    end
  end
  return false
end

function M.kind(env, overrides, mine)
  local from = env.from and env.from[1]
  local email = from and from.email and from.email:lower()
  if not email or email == '' then return nil end
  local o = overrides and overrides[email]
  if o then return o ~= 'inbox' and o or nil end
  if not M.automated(email) or M.answers_you(env, mine) then return nil end
  local s = ' ' .. vim.fn.tolower(((env.subject or ''):gsub('%s+', ' '))) .. ' '
  if said(s, alert_words, true) or said(s, alert_stems) then return nil end
  -- six digits or more alone: a code
  if s:match('%f[%d]%d%d%d%d%d%d%d*%f[%D]') and not s:find('#', 1, true) and said(s, words('code, pin, token'), true) then
    return nil
  end
  if said(s, feed_words, true) or s:find('%d%s?%% off') then return 'feed' end
  if said(s, due_words, true) then return nil end
  if said(s, paper_words, true) or said(s, paper_stems) or s:match('your .+ is ready') or
      s:match('ist bereit') or s:match('staat klaar') then
    return 'paper'
  end
  return 'feed'
end

local kind_names = { feed = true, paper = true, inbox = true }

-- entries_of(text): the { address, kind } entries a chunk of the kinds file builds, or nil and why
local function entries_of(text, name)
  local fn, err = load(text, '=' .. name, 't', {})
  if not fn then return nil, err end
  local ok, all = pcall(fn)
  if not ok then return nil, tostring(all) end
  if type(all) ~= 'table' then return nil, 'returns no list' end
  local out = {}
  for _, k in ipairs(all) do
    if type(k) == 'table' and type(k[1]) == 'string' and kind_names[k[2]] then table.insert(out, { k[1], k[2] }) end
  end
  return out
end

function M.load_kinds(path)
  local f = io.open(path, 'rb')
  if not f then return nil, 'cannot read ' .. path end
  local text = f:read('*a')
  f:close()
  return entries_of(text, vim.fn.fnamemodify(path, ':t'))
end

function M.kinds_rewrite(lines, email, kind)
  local out = {}
  for _, l in ipairs(lines) do
    -- a line that holds exactly this address's entry goes (read as data, whichever way it was written)
    local own = entries_of('return { ' .. l .. ' }', 'line')
    if not (own and #own == 1 and own[1][1]:lower() == email) then table.insert(out, l) end
  end
  local close
  for i = #out, 1, -1 do
    if out[i]:match('^}%s*$') then close = i break end
  end
  if not close then return nil, 'no closing } on a line of its own' end
  if kind then table.insert(out, close, string.format('  { %q, %q },', (email:gsub('%c', '')), kind)) end
  return out
end

-- by_sender(envelopes): see the top comment; a group's label is its sender's sender_name
function M.by_sender(envelopes)
  local groups, of = {}, {}
  for _, env in ipairs(envelopes) do
    local from = env.from and env.from[1]
    local key = from and from.email and from.email:lower() or ''
    if not of[key] then
      of[key] = { label = M.sender_name(from), envs = {} }
      table.insert(groups, of[key])
    end
    table.insert(of[key].envs, env)
  end
  local i, out = 0, {}
  for _, g in ipairs(groups) do
    local first = i + 1
    for _, env in ipairs(g.envs) do
      i = i + 1
      envelopes[i] = env
    end
    table.insert(out, { label = g.label, from = first, to = i })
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
