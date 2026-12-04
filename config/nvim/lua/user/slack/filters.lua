-- Slack's filters: switches over the unread and triage lists (the sidebar's Filters section) that narrow them in
-- nvim. Pure functions, no slackcli call, no buffer. Used by user/slack/chat (which rows a list shows, the
-- sidebar's counts and which conversations it lists, what R asks Slack for) and checks/nvim.lua (slack filters).
-- A view of the views file is a filter by its source (docs/slack.md, "Views"): dms, channels or mentions, the
-- sources that only narrow the unread list by what each unread conversation already says (DM or not, mentions
-- of you); every other source is a list of its own, a view.
--
--   filters.is_filter(source)        whether a view with this source is a filter
--   filters.split(views)             the views in two lists, filters and the rest, each in the order given; a view
--                                    is { name, ws, source } or { name = , ws = , source = }
--   filters.takes(kind)              whether the filters narrow a list of this kind: the unread and triage lists
--                                    (a conversation is shown whole or not at all); every other list (a
--                                    conversation's own, saved, a search, threads) shows everything
--   filters.passes(conv, on)         whether an unread conversation, { dm, mentions }, is left by the filters on
--                                    ({ [source] = true }): dms keeps DMs and group DMs, channels the rest,
--                                    mentions those with a mention of you (@channel and @here count, as Slack
--                                    counts them), each AND-ed with the others
--   filters.flip(on, source)         a copy of on with source switched: off when it was on, else on; dms and
--                                    channels are two answers to one question, the kind of conversation, so
--                                    switching one on switches the other off
--   filters.kind(on)                 the kind filter that is on: 'dms', 'channels' or nil
--   filters.types(on)                what slackcli's --types takes for that kind ('dms,groups', 'channels'), so an
--                                    unread list asks Slack for that kind alone; nil without a kind filter
local M = {}

local all = { dms = true, channels = true, mentions = true }
local other = { dms = 'channels', channels = 'dms' }
local types = { dms = 'dms,groups', channels = 'channels' }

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
  return kind == 'unread' or kind == 'triage'
end

function M.passes(conv, on)
  on = on or {}
  if on.dms and not conv.dm then return false end
  if on.channels and conv.dm then return false end
  if on.mentions and (conv.mentions or 0) == 0 then return false end
  return true
end

function M.flip(on, source)
  local out = {}
  for k, v in pairs(on or {}) do out[k] = v end
  out[source] = not out[source] or nil
  if out[source] and other[source] then out[other[source]] = nil end
  return out
end

function M.kind(on)
  on = on or {}
  return on.dms and 'dms' or on.channels and 'channels' or nil
end

function M.types(on)
  return types[M.kind(on) or '']
end

return M
