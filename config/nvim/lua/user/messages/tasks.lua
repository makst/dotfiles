-- The tasks of mail's and Slack's todo views (docs/himalaya.md, "Working through the tasks"): what is kept about
-- a task beyond its star or Later entry. Used by user/messages/triage (s on a task it suggested keeps its title
-- and ask), user/himalaya/mail and user/slack/chat (,n and e in the todo views). Nothing here asks himalaya or
-- Slack.
--
--   tasks.key_saved(ws, channel, ts)   a Slack task's key: its saved message (a mail's is triage.key_mail's)
--   tasks.get(key)        the kept task, { title, ask, why, note, about }, or nil
--   tasks.keep(key, suggestion, about)
--                         a task triage suggested and you accepted: its title and ask kept (nothing kept when it
--                         has neither)
--   tasks.set_note(key, text, about)
--                         ,n: your own note on the task (what to do, how to go about it); '' removes it
--   tasks.label(key)      the end of the task's row: its title, else its ask, else your note's first line; ✎ when
--                         a title has a note beside it; '' when nothing is kept
--   tasks.finished(key)   e: the task is done; what was kept goes
--
-- State, ${XDG_STATE_HOME:-~/.local/state}/inbox-tasks/ (mode 700), written only here:
--   tasks/<key>.json  a kept task: { key, kind = 'task', title, ask, why, note, about }
local M = {}

local root = (vim.env.XDG_STATE_HOME or vim.fn.expand('~/.local/state')) .. '/inbox-tasks'
local dir = root .. '/tasks'

function M.key_saved(ws, channel, ts) return 'slack-' .. ws .. '-' .. channel .. '-' .. ts end

-- cache[path] = { mtime, value }: a file is read again only when it changed (to the nanosecond: a note saved
-- twice in a second is still seen)
local cache = {}
function M.get(key)
  local path = dir .. '/' .. key .. '.json'
  local st = vim.uv.fs_stat(path)
  if not st then
    cache[path] = nil
    return nil
  end
  local mtime = st.mtime.sec .. '.' .. st.mtime.nsec
  local c = cache[path]
  if c and c.mtime == mtime then return c.value end
  local ok, value = pcall(vim.json.decode, table.concat(vim.fn.readfile(path), '\n'))
  value = ok and type(value) == 'table' and value or nil
  cache[path] = { mtime = mtime, value = value }
  return value
end

local function write(key, value)
  local path = dir .. '/' .. key .. '.json'
  vim.fn.mkdir(dir, 'p', tonumber('700', 8))
  vim.fn.writefile({ vim.json.encode(value) }, path)
  cache[path] = nil
end

function M.keep(key, s, about)
  if (s.title or '') == '' and (s.ask or '') == '' then return end
  write(key, { key = key, kind = 'task', title = s.title or '', ask = s.ask or '', why = s.why or '', about = about })
end

function M.set_note(key, text, about)
  local t = vim.deepcopy(M.get(key) or { key = key, kind = 'task', title = '', ask = '', why = '', about = about })
  t.note = text ~= '' and text or nil
  if not t.note and t.title == '' and t.ask == '' then
    os.remove(dir .. '/' .. key .. '.json')
    return
  end
  write(key, t)
end

function M.label(key)
  local t = M.get(key) or {}
  local note = (t.note or '') ~= '' and t.note:match('^[^\n]*') or nil
  local text = (t.title or '') ~= '' and t.title or (t.ask or '') ~= '' and t.ask or note or ''
  if note and text ~= note then text = text .. '  ✎' end
  return text
end

function M.finished(key)
  os.remove(dir .. '/' .. key .. '.json')
  cache[dir .. '/' .. key .. '.json'] = nil
end

return M
