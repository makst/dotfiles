-- Completion while writing a Slack message: a blink.cmp source (user/lsp/blink/config.lua lists it as the provider
-- slack_write) that offers, in the write buffer only (user/slack/chat sets b:slack_write there), @ people (initials,
-- name and handle), # the workspace's channels and : emoji (Slack's, then the workspace's own). Accepting one puts
-- @handle, #channel or :name: in the text; :w turns the first two into Slack's mentions (user/slack/mentions).
-- The names come from chat.write_data (the users `slackcli users list` gave, the conversations ;# lists, the emoji
-- list); until they are loaded the menu has nothing for that sign. match and items are pure, for checks/nvim.lua.
--
--   complete.match(before)       the @, # or : the cursor is in, from the text before it: sign, query, column (0-based
--                                of the sign), or nil. The sign must start the line or follow a space or an opening
--                                bracket (not ada@example.com, not 12:30), and a : needs a letter after it
--   complete.items(data, sign, query)  { { label, filter, text } }: what to offer for the sign, text being what
--                                replaces sign and query. data: { people, channels, emoji (name = character), own }
local M = {}

function M.match(before)
  local from, sign, query = before:match('()([@#:])([%w_.+%-\128-\255]*)$')
  if not from then return nil end
  local prev = from > 1 and before:sub(from - 1, from - 1) or ''
  if prev ~= '' and not prev:match('[%s%(%[{"\'>]') then return nil end
  if sign == ':' and not query:match('^[%a]') then return nil end
  return sign, query, from - 1
end

function M.items(data, sign, query)
  local out = {}
  local q = (query or ''):lower()
  local function add(label, filter, text)
    table.insert(out, { label = label, filter = filter, text = text })
  end
  if sign == '@' then
    local look = require('user.messages.look')
    for _, p in ipairs(data.people or {}) do
      local handle, real = p.name or '', p.real_name or ''
      add(string.format('%s  %s  @%s', look.initials(real ~= '' and real or handle), real ~= '' and real or handle, handle),
        handle .. ' ' .. real, '@' .. handle)
    end
    for _, word in ipairs({ 'here', 'channel', 'everyone' }) do add('@' .. word, word, '@' .. word) end
  elseif sign == '#' then
    for _, c in ipairs(data.channels or {}) do add('#' .. c.name, c.name, '#' .. c.name) end
  elseif sign == ':' then
    -- a name holding the query, so a list of 1900 stays short (blink ranks what is left)
    local seen = {}
    for name, char in pairs(data.emoji or {}) do
      if not name:match('^skin%-tone') and (q == '' or name:find(q, 1, true)) then
        seen[name] = true
        add(char .. '  :' .. name .. ':', name, ':' .. name .. ':')
      end
    end
    for _, name in ipairs(data.own or {}) do
      if not seen[name] and (q == '' or name:find(q, 1, true)) then add('··  :' .. name .. ':', name, ':' .. name .. ':') end
    end
  end
  return out
end

-- the blink.cmp source: new(opts, config), enabled, get_trigger_characters, get_completions
local source = {}
source.__index = source

function source.new() return setmetatable({}, source) end

function source:enabled() return vim.b.slack_write == true end

function source:get_trigger_characters() return { '@', '#', ':' } end

function source:get_completions(ctx, callback)
  local empty = { items = {}, is_incomplete_forward = false, is_incomplete_backward = false }
  local data = require('user.slack.chat').write_data(ctx.bufnr)
  local before = ctx.line:sub(1, ctx.cursor[2])
  local sign, query, col = M.match(before)
  if not (data and sign) then return callback(empty) end
  local row = ctx.cursor[1] - 1
  local items = {}
  for _, it in ipairs(M.items(data, sign, query)) do
    table.insert(items, {
      label = it.label, filterText = it.filter, kind = vim.lsp.protocol.CompletionItemKind.Text,
      textEdit = { newText = it.text, range = { start = { line = row, character = col },
        ['end'] = { line = row, character = ctx.cursor[2] } } },
    })
  end
  callback({ items = items, is_incomplete_forward = true, is_incomplete_backward = true })
end

M.new = source.new

return M
