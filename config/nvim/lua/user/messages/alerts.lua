-- Alerts of mail and Slack (docs/slack.md and docs/himalaya.md, "Alerts"): what came in that needs you, told once:
-- a person's Slack DM, a Slack message that mentions you by name, a person's mail to your own address. A macOS
-- notification whose click brings you to the message, and a badge in tmux's status line while one is unread.
-- Used by user/slack/chat and user/himalaya/mail, which find the candidates in their answers and offer them (only
-- the nvim that watches: user/messages/watch) and say which are still unread (settle, in any nvim: after e, after
-- an answer); by terminal-notifier's click, which calls open through `nvim --server`; and by checks/nvim.lua
-- (alerts), which calls the pure parts.
--
--   alerts.offer(source, items[, on_screen])
--                    the candidates of an answer: items { { id, kind ('dm' | 'mention' | 'mail'), at (os.time), who,
--                    where (#channel; nil for a DM or a mail), text (its first line), open (what the tool's
--                    open_message takes) } }; the ones not alerted yet and newer than the last offer of the source
--                    ('slack:<workspace>', 'mail:<account>') are kept and notified, all in one notification when
--                    several came at once, but not one on_screen(item) says this nvim shows in its focused reader
--   alerts.settle(source, pending)
--                    pending(item) false: that alerted item was read (the badge drops it); nil: no news of it
--   alerts.open(token)
--                    the click: tmux's client you used last to this nvim's pane, its terminal to the front, and
--                    the message opened in the reader (chat.open_message, mail.open_message)
--   Pure: alerts.fresh(state, source, items, now), alerts.badge(state), alerts.title(item), alerts.summary(items)
--
-- State: <stdpath state>/messages/alerts.json (~/.local/state/nvim/messages/), written only here, through a file
-- renamed into place: { since = { [source] = time of its last offer }, items = { [id] = { source, kind, at, title,
-- text, token, open, pending } } }, what was alerted, so two nvims or a restart don't alert twice. An item stays 7
-- days, pending while it is unread. A missing or broken file: nothing alerted yet, and only the last 15 minutes
-- are new.
-- tmux: the global user option @inbox_alerts, set here: '@2 ✉1' (the pending Slack items, the mail ones), unset
-- when none; status-right in config/tmux/tmux.conf shows it.
local M = {}

local function file() return vim.fn.stdpath('state') .. '/messages/alerts.json' end

local function load()
  local f = io.open(file())
  local text = f and f:read('*a')
  if f then f:close() end
  local ok, st = pcall(vim.json.decode, text or '', { luanil = { object = true, array = true } })
  if not ok or type(st) ~= 'table' then st = {} end
  st.since = type(st.since) == 'table' and st.since or {}
  st.items = type(st.items) == 'table' and st.items or {}
  return st
end

local function save(st)
  local path = file()
  local ok = pcall(function()
    vim.fn.mkdir(vim.fn.fnamemodify(path, ':h'), 'p')
    local tmp = path .. '.' .. vim.uv.os_getpid() .. '.tmp'
    vim.fn.writefile({ vim.json.encode({ since = st.since, items = vim.tbl_isempty(st.items) and vim.empty_dict() or st.items }) }, tmp)
    assert(vim.uv.fs_rename(tmp, path))
  end)
  if not ok then vim.notify('Could not write ' .. path, vim.log.levels.WARN) end
end

local function token(id) return vim.fn.sha256(id):sub(1, 12) end

function M.fresh(st, source, items, now)
  local since = math.max(st.since[source] or (now - 900), now - 3600) - 300
  local out = {}
  for _, it in ipairs(items) do
    if not st.items[it.id] and (tonumber(it.at) or 0) > since then table.insert(out, it) end
  end
  table.sort(out, function(a, b) return a.at > b.at end)
  return out
end

function M.badge(st)
  local slack, mail = 0, 0
  for _, it in pairs(st.items) do
    if it.pending and it.kind == 'mail' then mail = mail + 1 elseif it.pending then slack = slack + 1 end
  end
  local parts = {}
  if slack > 0 then table.insert(parts, '@' .. slack) end
  if mail > 0 then table.insert(parts, '✉' .. mail) end
  return table.concat(parts, ' ')
end

function M.title(it)
  if it.kind == 'mail' then return it.who .. ' · mail' end
  return it.who .. (it.where and (' in ' .. it.where) or ' · DM')
end

-- summary(items): one notification for items (newest first): { title, text, token } of the newest alone, or `3
-- new: Ada L., Jonas K.` with the newest's title and text, which a click opens
function M.summary(items)
  local first = items[1]
  if #items == 1 then return { title = M.title(first), text = first.text or '', token = token(first.id) } end
  local names, seen = {}, {}
  for _, it in ipairs(items) do
    if not seen[it.who] then
      seen[it.who] = true
      table.insert(names, it.who)
    end
  end
  return { title = #items .. ' new: ' .. table.concat(names, ', '), text = M.title(first) .. ': ' .. (first.text or ''),
    token = token(first.id) }
end

-- publish(st): the badge to tmux, when this nvim runs in it
local function publish(st)
  if not vim.env.TMUX or vim.fn.executable('tmux') == 0 then return end
  local b = M.badge(st)
  vim.system(b ~= '' and { 'tmux', 'set', '-g', '@inbox_alerts', b } or { 'tmux', 'set', '-gu', '@inbox_alerts' },
    { text = true }, function() end)
end

-- focused: whether this nvim has the focus (tmux passes it on: focus-events), for on_screen
local focused = true
vim.api.nvim_create_autocmd({ 'FocusGained', 'FocusLost' }, { group = vim.api.nvim_create_augroup('user.messages.alerts', {}),
  callback = function(ev) focused = ev.event == 'FocusGained' end })

-- notify(items): one notification through terminal-notifier (as config/agent/hooks/notify.sh and
-- config/github/watch send theirs), grouped by the message it opens, as the GitHub watcher groups by pull
-- request, so one answer's alerts don't take the place of another's; its click runs open in this nvim's server
local function notify(items)
  if vim.fn.executable('terminal-notifier') == 0 then return end
  local s = M.summary(items)
  local text = vim.trim((s.text:gsub('%s+', ' ')))
  if vim.fn.strchars(text) > 200 then text = vim.fn.strcharpart(text, 0, 199) .. '…' end
  -- it can't read a message that starts with one of these unless it's escaped
  if text:match('^[-%[%(%{"\']') then text = '\\' .. text end
  local cmd = { 'terminal-notifier', '-title', s.title, '-message', text ~= '' and text or ' ',
    '-group', 'inbox-' .. s.token }
  if vim.v.servername ~= '' then
    vim.list_extend(cmd, { '-execute', vim.fn.shellescape(vim.v.progpath) .. ' --server ' .. vim.fn.shellescape(vim.v.servername) ..
      ' --remote-expr ' .. vim.fn.shellescape("v:lua.require'user.messages.alerts'.open('" .. s.token .. "')") })
  end
  vim.system(cmd, { text = true }, function() end)
end

-- prune(st, now): items older than 7 days go
local function prune(st, now)
  for id, it in pairs(st.items) do
    if now - (tonumber(it.at) or 0) > 7 * 86400 then st.items[id] = nil end
  end
end

function M.offer(source, items, on_screen)
  local st, now = load(), os.time()
  local new = M.fresh(st, source, items, now)
  st.since[source] = now
  local loud = {}
  for _, it in ipairs(new) do
    st.items[it.id] = { source = source, kind = it.kind, at = it.at, title = M.title(it), text = it.text,
      token = token(it.id), open = it.open, pending = true }
    if not (focused and on_screen and on_screen(it)) then table.insert(loud, it) end
  end
  prune(st, now)
  save(st)
  if #new > 0 then publish(st) end
  if #loud > 0 then notify(loud) end
end

function M.settle(source, pending)
  local st, changed = load(), false
  for _, it in pairs(st.items) do
    if it.source == source and it.pending and pending(it) == false then it.pending, changed = false, true end
  end
  if changed then
    save(st)
    publish(st)
  end
end

-- app_of(pid): the .app a process runs in (a tmux client's terminal), going up its parents
local function app_of(pid)
  while pid and pid > 1 do
    local comm = vim.trim(vim.fn.system({ 'ps', '-o', 'comm=', '-p', tostring(pid) }))
    if vim.v.shell_error ~= 0 then return nil end
    local app = comm:match('^(.-%.app)/Contents/MacOS/')
    if app then return app end
    pid = tonumber(vim.trim(vim.fn.system({ 'ps', '-o', 'ppid=', '-p', tostring(pid) })))
  end
end

-- to_pane(): the tmux client you used last switched to this nvim's pane, its terminal app to the front
local function to_pane()
  if not (vim.env.TMUX and vim.env.TMUX_PANE) or vim.fn.executable('tmux') == 0 then return end
  local newest, client, pid = -1, nil, nil
  for _, line in ipairs(vim.fn.systemlist({ 'tmux', 'list-clients', '-F', '#{client_activity} #{client_name} #{client_pid}' })) do
    local at, name, p = line:match('^(%d+) (.+) (%d+)$')
    if at and tonumber(at) > newest then newest, client, pid = tonumber(at), name, tonumber(p) end
  end
  if not client then return end
  vim.fn.system({ 'tmux', 'switch-client', '-c', client, '-t', vim.env.TMUX_PANE })
  local app = app_of(pid)
  if app then vim.system({ 'open', '-a', app }, {}, function() end) end
end

function M.open(tok)
  vim.schedule(function()
    local item
    for _, it in pairs(load().items) do
      if it.token == tok then item = it end
    end
    if not item then return vim.notify('That alert is no longer kept', vim.log.levels.INFO) end
    to_pane()
    local o = item.open or {}
    if o.tool == 'slack' then
      require('user.slack.chat').open_message(o)
    elseif o.tool == 'mail' then
      require('user.himalaya.mail').open_message(o)
    end
  end)
  return ''
end

return M
