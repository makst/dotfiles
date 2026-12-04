-- Slack's filters: switches over the list on the right (the sidebar's Filters section) that narrow it in nvim,
-- with nothing new asked of Slack. Pure functions, no slackcli call, no buffer. Used by user/slack/chat (which
-- rows a list shows, the sidebar's counts and which conversations it lists) and checks/nvim.lua (slack filters).
-- A view of the views file is a filter by its source (docs/slack.md, "Views"): dms, channels or mentions, the
-- sources that only narrow the unread list by what each unread conversation already says (DM or not, mentions
-- of you); every other source is a list of its own, a view.
--
--   filters.is_filter(source)        whether a view with this source is a filter
--   filters.split(views)             the views in two lists, filters and the rest, each in the order given; a view
--                                    is { name, ws, source } or { name = , ws = , source = }
--   filters.takes(kind)              which lists the filters narrow, by the list's kind: 'conversations' for the
--                                    unread and triage lists (a conversation is shown whole or not at all),
--                                    'messages' for a conversation's own list (only mentions applies), nil for
--                                    the rest (saved, a search, threads), which show everything
--   filters.passes(conv, on)         whether an unread conversation, { dm, mentions }, is left by the filters on
--                                    ({ [source] = true }): dms and channels are two answers to one question,
--                                    the kind of conversation, so one of them keeps that kind and both or neither
--                                    keep every kind; mentions keeps those with a mention of you, AND-ed with it
--   filters.with(on, source)         a copy of on with source on too (what a filter that is off would leave)
--   filters.keeps_message(msg, on, me, dm)
--                                    whether a message of a conversation's own list is left: with mentions on,
--                                    the ones whose text mentions me (<@me>), every one in a DM (all of a DM is
--                                    for you); the kind filters don't apply to one conversation. nil when me
--                                    isn't known yet and it matters
local M = {}

local all ={ dms = true, channels = true, mentions = true }

function M.is_filter(source)
  return all[vim.trim(source or '')] == true
end

function M.split(views)
  local fs, rest = {}, {}
  for _, v in ipairs(views or {}) do
    if type(v) == 'table' then table.insert(M.is_filter(v.source or v[3]) and fs or rest, v) end
  end
  return fs, rest
end

function M.takes(kind)
  if kind == 'unread' or kind == 'triage' then return 'conversations' end
  if kind == 'channel' then return 'messages' end
  return nil
end

function M.passes(conv, on)
  on = on or {}
  if on.dms ~= on.channels then
    if on.dms and not conv.dm then return false end
    if on.channels and conv.dm then return false end
  end
  if on.mentions and (conv.mentions or 0) == 0 then return false end
  return true
end

function M.with(on, source)
  local out = {}
  for k, v in pairs(on or {}) do out[k] = v end
  out[source] = true
  return out
end

function M.keeps_message(msg, on, me, dm)
  if not (on or {}).mentions or dm then return true end
  if not me then return nil end
  local text = tostring(msg.text or '')
  return text:find('<@' .. me .. '[|>]') ~= nil
end

return M
