-- Gmail's own API, for the one thing a Gmail account read from a neverest store can't do through himalaya:
-- archive, which in Gmail is taking the INBOX label off (the store has no All Mail to move a mail to). Used by
-- user/himalaya/mail.lua (M.move: the `archive` entry of M's picker, and u putting the label back); nothing
-- else here talks to Google (docs/himalaya.md, "Reading from a store", and Decisions).
--
-- Usage: require('user.himalaya.gmail').labels(account, message_ids, { add = {…}, remove = {…} }, on_done, on_fail)
-- The token comes from `ortie token show -a <account>` (docs/ortie.md: the ortie account is named as the himalaya
-- one), given to curl on stdin as a header so it is never in a command line. Each mail is found by its
-- Message-ID (`rfc822msgid:`), then all of them are changed with one batchModify. Relies on curl and ortie;
-- changes the labels of the user's mail on Google's side, nothing on disk.
--
-- Exactly one of on_done and on_fail is called, once: every path (no tool, no token, a lookup that failed or found
-- nothing, the change refused, ortie or curl taking over 20 s) ends in one of them. Nothing is changed unless every
-- mail was found: a half-done archive would leave rows on screen that Gmail still has in the inbox. A Message-ID
-- found under several Gmail ids (the same mail in several labels) changes them all, at most 5 per mail.
--   gmail.mids(envelopes)   the Message-IDs of the envelopes, or nil and how many have none (an archive is
--                           refused up front then)
local M = {}

local timeout = 20000 -- ms: ortie and curl are given this long
local per_mail = 5

local api = 'https://gmail.googleapis.com/gmail/v1/users/me/messages'

-- curl(token, args, body, on_done): runs curl with the token as an Authorization header read from stdin, and
-- calls on_done(ok, decoded JSON or the error text) on the main loop
local function curl(token, args, body, on_done)
  local cmd = { 'curl', '-sS', '--fail-with-body', '--max-time', '20', '-H', '@-' }
  if body then vim.list_extend(cmd, { '-H', 'Content-Type: application/json', '--data-binary', body }) end
  vim.list_extend(cmd, args)
  vim.system(cmd, { text = true, timeout = timeout, stdin = 'Authorization: Bearer ' .. token .. '\n' }, function(res)
    vim.schedule(function()
      local ok, data = pcall(vim.json.decode, res.stdout ~= '' and res.stdout or '{}')
      if res.code ~= 0 then
        local why = ok and type(data) == 'table' and data.error and data.error.message or vim.trim(res.stderr or '')
        return on_done(false, why ~= '' and why or (res.code == 124 and 'timed out' or ('curl exit ' .. res.code)))
      end
      on_done(ok, ok and data or 'not JSON')
    end)
  end)
end

-- query(mid): the search that finds one mail by its Message-ID, URL-encoded
function M.query(mid)
  mid = tostring(mid or ''):gsub('^<', ''):gsub('>$', '')
  return (('rfc822msgid:' .. mid):gsub('[^%w%-%._~]', function(c) return string.format('%%%02X', c:byte()) end))
end

function M.mids(envelopes)
  local out, missing = {}, 0
  for _, env in ipairs(envelopes) do
    local mid = env.messageId
    if type(mid) == 'string' and mid ~= '' then table.insert(out, mid) else missing = missing + 1 end
  end
  if missing > 0 then return nil, missing end
  return out
end

function M.labels(account, mids, change, on_done, on_fail)
  local finished = false
  local function fail(why)
    if finished then return end
    finished = true
    vim.notify('Gmail (' .. account .. '): ' .. why, vim.log.levels.ERROR)
    if on_fail then on_fail(why) end
  end
  local function done(n)
    if finished then return end
    finished = true
    if on_done then on_done(n) end
  end
  if vim.fn.executable('curl') == 0 or vim.fn.executable('ortie') == 0 then return fail('needs curl and ortie') end
  if #mids == 0 then return fail('no Message-ID to find the mail by') end
  vim.system({ 'ortie', 'token', 'show', '-a', account }, { text = true, timeout = timeout }, function(res)
    vim.schedule(function()
      local token = vim.trim(res.stdout or '')
      if res.code ~= 0 or token == '' then
        return fail('no token from ortie: ' .. (res.code == 124 and 'timed out' or vim.trim(res.stderr or '')))
      end
      local found, seen, left, lost = {}, {}, #mids, {}
      for _, mid in ipairs(mids) do
        curl(token, { api .. '?maxResults=' .. per_mail .. '&q=' .. M.query(mid) }, nil, function(ok, data)
          local n = 0
          if ok and type(data) == 'table' then
            for _, m in ipairs(data.messages or {}) do
              if n < per_mail and type(m) == 'table' and m.id and not seen[m.id] then
                seen[m.id] = true
                n = n + 1
                table.insert(found, m.id)
              end
            end
          end
          if n == 0 then table.insert(lost, ok and 'not found' or tostring(data)) end
          left = left - 1
          if left > 0 then return end
          if #lost > 0 then
            return fail(#lost == #mids and 'none of the mails found by their Message-ID' or
              (#lost .. ' of ' .. #mids .. ' mails not found (' .. lost[1] .. '): nothing was changed'))
          end
          local body = vim.json.encode({ ids = found, addLabelIds = change.add or {}, removeLabelIds = change.remove or {} })
          curl(token, { api .. '/batchModify' }, body, function(ok2, err)
            if not ok2 then return fail(tostring(err)) end
            done(#found)
          end)
        end)
      end
    end)
  end)
end

return M
