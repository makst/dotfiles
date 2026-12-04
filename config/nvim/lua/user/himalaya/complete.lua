-- Completion of the addresses on a mail's To:, Cc: and Bcc: lines while writing: a blink.cmp source
-- (user/lsp/blink/config.lua lists it as the provider mail_write) that answers only in a write buffer (user/himalaya/mail
-- sets b:mail_write there), only on those three header lines and not once the body has started. It offers
-- "Name <address>" from what nvim already knows of the account: the senders the sidebar tallied (kept in the cache as
-- `senders`) and the senders and recipients of the mail in lists that are open, most mails first, never an
-- address that only sends (no-reply, notifications). Accepting one puts it in place of what was typed after the
-- last comma. match, book and items are pure, for checks/nvim.lua.
--
--   complete.match(lines, row, col)  the header the cursor is in and what is typed after the last comma: query,
--                                    column (0-based, bytes) where it starts, or nil off the To:, Cc: and Bcc:
--                                    lines. lines: the buffer's lines, row (1-based) and col (0-based) the cursor
--   complete.book(groups, mine)      the address book of envelope lists (each envelope's from, to and cc): { { name,
--                                    email, count } }, most mails first, one entry per address whatever its case,
--                                    without the account's own address (mine, lower case) and automated senders
--   complete.items(book, query)      { { label, filter, text } } for the query (what it is typed so far)
local M = {}

local senders = require('user.himalaya.senders')

local headers = { to = true, cc = true, bcc = true }

function M.match(lines, row, col)
  for i = 1, row - 1 do
    if lines[i] == '' then return nil end
  end
  local before = (lines[row] or ''):sub(1, col)
  local name, rest = before:match('^(%a+):%s*(.*)$')
  if not (name and headers[name:lower()]) then return nil end
  -- after the last comma that is outside quotes
  local start, quoted = 1, false
  for i = 1, #rest do
    local ch = rest:sub(i, i)
    if ch == '"' then quoted = not quoted end
    if ch == ',' and not quoted then start = i + 1 end
  end
  local query = rest:sub(start):gsub('^%s+', '')
  return query, col - #query
end

function M.book(groups, mine)
  local by, order = {}, {}
  for _, envelopes in ipairs(groups or {}) do
    for _, env in ipairs(envelopes) do
      for _, field in ipairs({ 'from', 'to', 'cc' }) do
        for _, a in ipairs(env[field] or {}) do
          local email = (a.email or ''):lower()
          if email ~= '' and email ~= mine and not senders.automated(email) then
            local entry = by[email]
            if not entry then
              entry = { email = email, count = 0 }
              by[email] = entry
              table.insert(order, entry)
            end
            entry.count = entry.count + 1
            if not entry.name and a.name and a.name ~= '' then entry.name = senders.clean_name(a.name) end
          end
        end
      end
    end
  end
  table.sort(order, function(a, b)
    if a.count ~= b.count then return a.count > b.count end
    return (a.name or a.email):lower() < (b.name or b.email):lower()
  end)
  return order
end

function M.items(book, query)
  local q = (query or ''):lower():gsub('^"', '')
  local out = {}
  for _, a in ipairs(book or {}) do
    local text = senders.address(a)
    if q == '' or ((a.name or '') .. ' ' .. a.email):lower():find(q, 1, true) then
      table.insert(out, { label = text, filter = (a.name or '') .. ' ' .. a.email, text = text })
    end
  end
  return out
end

-- the blink.cmp source: new(opts, config), enabled, get_trigger_characters, get_completions
local source = {}
source.__index = source

function source.new() return setmetatable({}, source) end

function source:enabled() return vim.b.mail_write == true end

function source:get_trigger_characters() return { ',' } end

function source:get_completions(ctx, callback)
  local empty = { items = {}, is_incomplete_forward = false, is_incomplete_backward = false }
  local book = require('user.himalaya.mail').write_book(ctx.bufnr)
  local lines = vim.api.nvim_buf_get_lines(ctx.bufnr, 0, ctx.cursor[1], false)
  local query, col = M.match(lines, ctx.cursor[1], ctx.cursor[2])
  if not (book and query) then return callback(empty) end
  local row, items = ctx.cursor[1] - 1, {}
  for rank, it in ipairs(M.items(book, query)) do
    table.insert(items, {
      label = it.label, filterText = it.filter, sortText = string.format('%06d', rank),
      kind = vim.lsp.protocol.CompletionItemKind.Text,
      textEdit = { newText = it.text, range = { start = { line = row, character = col },
        ['end'] = { line = row, character = ctx.cursor[2] } } },
    })
  end
  callback({ items = items, is_incomplete_forward = true, is_incomplete_backward = true })
end

M.new = source.new

return M
