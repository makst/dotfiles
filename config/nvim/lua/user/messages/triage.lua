-- ★ triage in mail's and Slack's lists (docs/himalaya.md, "Triage"): the suggestions inbox_triage (zsh/bin) left,
-- read here, and what you then did, written back. Used by user/himalaya/mail and user/slack/chat, which list the
-- unread as usual and ask this file how to order, mark and group them; nothing here asks himalaya, Slack or
-- Claude, and nothing here starts a run: inbox_triage is started from the shell only.
--
--   triage.key_mail(account, message_id)   the key inbox_triage gives a mail: mail-<account>-<16 hex of sha256>
--   triage.key_slack(ws, channel)          the key of a Slack conversation: slack-<ws>-<channel>
--   triage.get(key)       the suggestion, { kind (read | task | decide), why, title, ask, message, latest }, or nil
--   triage.order(rows, key_of)
--                         rows in place, grouped read, task, decide, then those without a suggestion, each group in
--                         the order it had; returns groups, { { kind, from, to } } (row numbers)
--   triage.mark(buf, ns, groups)
--                         a heading line above each group ("mark read · 4"), as virtual lines, so a row stays a line;
--                         a group's label when it has one (mail's sender list: { label, from, to }, "Run failed ·
--                         2"), else its kind's; a group with neither draws none
--   triage.select_keys(buf, groups_of)
--                         ip / ap in visual and operator mode select the group under the cursor (vip e: a group
--                         at once; the keys are in user/messages/keymaps); groups_of() gives the list's groups
--   triage.handled(key, did, about[, task_key])
--                         you pressed e (did = 'read') or s ('task') on the item: its suggestion is removed, and
--                         when it said otherwise, a line goes into overrides.log, which teaches the next run;
--                         about: a short description (sender, subject) for that line. A task suggestion you
--                         accept with s is kept by user/messages/tasks under task_key (default key), so the todo
--                         view shows its title and the agent gets its ask
--   triage.restore(key, suggestion)
--                         the action was undone (mail's u): the suggestion triage.get gave before it is put
--                         back (nil: nothing to put back); the line it left in overrides.log stays
--   triage.bar()          for the list's bar: when inbox_triage last ran, '' when never (the text of an
--                         inbox_triage that never ran: '  inbox_triage never ran')
--   triage.counts(keys)   for the sidebar's Triage section: how many of the keys have each suggestion,
--                         { read = n, task = n, decide = n, none = n } (none: no suggestion left)
--   triage.labels         the group's names as the list's headings and the sidebar write them, by kind (read,
--                         task, decide, none: 'mark read', 'tasks', 'you decide', 'not sorted yet'); the
--                         groups come in the order of triage.kinds
--   triage.entries(counts, id_of, open)
--                         the sidebar entries of a counts table (user/messages/sidebar's shape): one per group
--                         above zero, in the order of triage.kinds, text its label, badge its count, unread;
--                         id_of(kind) is each entry's id, open(kind) what Enter does
--   triage.note()         the sidebar section's note, bar() without its indent: 'sorted 14:02'; nil when bar() is ''
--
-- State: ${XDG_STATE_HOME:-~/.local/state}/inbox-tasks/triage/, described in zsh/bin/inbox_triage.
local M = {}

local dir = (vim.env.XDG_STATE_HOME or vim.fn.expand('~/.local/state')) .. '/inbox-tasks/triage'
local order = { read = 1, task = 2, decide = 3 }
local labels = { read = 'mark read', task = 'tasks', decide = 'you decide', none = 'not sorted yet' }
M.labels = labels
M.kinds = { 'read', 'task', 'decide', 'none' }

function M.key_mail(account, message_id)
  return 'mail-' .. account .. '-' .. vim.fn.sha256(message_id or ''):sub(1, 16)
end

function M.key_slack(ws, channel) return 'slack-' .. ws .. '-' .. channel end

-- cache[path] = { mtime, value }: a file is read again only when it changed
local cache = {}
local function load(path)
  local st = vim.uv.fs_stat(path)
  if not st then
    cache[path] = nil
    return nil
  end
  local c = cache[path]
  local mtime = st.mtime.sec .. '.' .. st.mtime.nsec
  if c and c.mtime == mtime then return c.value end
  local ok, value = pcall(vim.json.decode, table.concat(vim.fn.readfile(path), '\n'))
  value = ok and type(value) == 'table' and order[value.kind] and value or nil
  cache[path] = { mtime = mtime, value = value }
  return value
end

function M.get(key) return load(dir .. '/' .. key .. '.json') end

function M.order(rows, key_of)
  local rank = {}
  for i, row in ipairs(rows) do
    local s = M.get(key_of(row))
    rank[row] = { s and order[s.kind] or 4, i }
  end
  table.sort(rows, function(a, b)
    local x, y = rank[a], rank[b]
    if x[1] ~= y[1] then return x[1] < y[1] end
    return x[2] < y[2]
  end)
  local groups = {}
  for i, row in ipairs(rows) do
    local kind = ({ 'read', 'task', 'decide', 'none' })[rank[row][1]]
    local last = groups[#groups]
    if last and last.kind == kind then last.to = i else table.insert(groups, { kind = kind, from = i, to = i }) end
  end
  return groups
end

function M.mark(buf, ns, groups)
  local drawn = false
  for _, g in ipairs(groups) do
    local label = g.label or (g.kind and labels[g.kind])
    if label then
      local lines = { { { label .. ' · ' .. (g.to - g.from + 1), 'MessagesDay' } } }
      if drawn then table.insert(lines, 1, { { '' } }) end
      drawn = true
      vim.api.nvim_buf_set_extmark(buf, ns, g.from - 1, 0, { virt_lines = lines, virt_lines_above = true, strict = false })
    end
  end
end

function M.select_keys(buf, groups_of)
  require('user.messages.keymaps').triage_keys(buf, function()
    local line = vim.fn.line('.')
    for _, g in ipairs(groups_of() or {}) do
      if line >= g.from and line <= g.to then
        if vim.fn.mode():match('[vV\22]') then vim.cmd('normal! \27') end
        vim.api.nvim_win_set_cursor(0, { g.from, 0 })
        vim.cmd('normal! V')
        vim.api.nvim_win_set_cursor(0, { g.to, 0 })
        return
      end
    end
  end)
end

function M.handled(key, did, about, task_key)
  local s = M.get(key)
  if not s then return end
  if did == 'task' and s.kind == 'task' then require('user.messages.tasks').keep(task_key or key, s, about) end
  local path = dir .. '/' .. key .. '.json'
  os.remove(path)
  cache[path] = nil
  local agreed = (did == 'read' and s.kind == 'read') or (did == 'task' and s.kind == 'task')
  if agreed then return end
  local line = string.format('%s\t%s: suggested %s (%s), did %s', os.date('%Y-%m-%d %H:%M'),
    (about or key):gsub('[\t\n]', ' '), s.kind, s.why or '', did)
  local f = io.open(dir .. '/overrides.log', 'a')
  if f then
    f:write(line, '\n')
    f:close()
  end
end

function M.restore(key, suggestion)
  if not suggestion then return end
  local path = dir .. '/' .. key .. '.json'
  vim.fn.mkdir(dir, 'p', tonumber('700', 8))
  vim.fn.writefile({ vim.json.encode(suggestion) }, path)
  cache[path] = nil
end

function M.bar()
  local path = dir .. '/runs.log'
  if vim.fn.filereadable(path) == 0 then return '  inbox_triage never ran' end
  local last = vim.fn.readfile(path, '', -1)[1] or ''
  local when = last:match('^([^\t]+)')
  return when and ('  sorted ' .. when) or ''
end

-- counts(keys): how many of the keys have each kind of suggestion (none: nothing left for it)
function M.counts(keys)
  local out = { read = 0, task = 0, decide = 0, none = 0 }
  for _, key in ipairs(keys) do
    local s = M.get(key)
    local kind = s and s.kind or 'none'
    out[kind] = out[kind] + 1
  end
  return out
end

-- entries(counts, id_of, open): the sidebar's entries for counts (see the top comment)
function M.entries(counts, id_of, open)
  local out = {}
  for _, kind in ipairs(M.kinds) do
    if (counts[kind] or 0) > 0 then
      table.insert(out, { id = id_of(kind), text = labels[kind], badge = tostring(counts[kind]), unread = true,
        open = function() open(kind) end })
    end
  end
  return out
end

-- note(): the sidebar section's note: when inbox_triage last ran, without bar()'s indent; nil when bar() has none
function M.note()
  local text = vim.trim(M.bar())
  return text ~= '' and text or nil
end

return M
