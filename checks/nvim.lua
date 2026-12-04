-- nvim.lua <repo> <lua files…>: the nvim checks of check_dotfiles, run by `nvim --clean --headless -l`, so no
-- config or plugin is loaded. Prints one line per problem, prefixed with its check, and a count per check:
--   syntax:   every Lua file compiles
--   requires: every require('user.…') has its file, and every file is required from init.lua (none is dead)
--   plugins:  lua/user/plugins.lua and lazy-lock.json list the same plugins, and the specs use only keys
--             lazy.nvim knows; it ignores the others silently, so `dependecies = …` would do nothing
--   descs:    every key the config binds has a desc, so the keys picker (;?) shows it
--   keymaps:  every key the config binds is bound in a keymaps.lua, so looking there finds it
--   internals: a plugin's modules beyond what it documents are required from one file of lua/user/ at most,
--             so an update that moves them breaks one place (docs/design.md, "Fits in one head", item 6)
--   views:    each mail view a new Mac starts with (config/machine/himalaya-views.lua) has a name, an account
--             of config/himalaya/config.toml, a mailbox and a search (and 'triage' or 'todo' as a fifth field, the
--             sidebar's Triage section; a filter, mailbox '*', has none and a search), and no account has two of
--             one name; each
--             Slack view (config/machine/slack-views.lua) has a name, the workspace '*' and a source, each name once
--   unread:   mail opens a message without --seen, its e / U mark read / unread one way and s stars and marks
--             read, so unread means not handled yet in mail as in Slack (docs/himalaya.md, "Decisions")
--   nowait:   mail's and Slack's list and reader keys are bound nowait, so c, g/ and the like act at once
--   triage:   user/messages/triage.lua counts a list of keys by suggestion (the sidebar's Triage section), in a
--             throwaway state directory
--   cache:    user/messages/cache.lua makes directories mode 700 and files 600, gives back what it was given,
--             drops a corrupt file (in a throwaway cache directory)
--   thread:   user/messages/markdown.lua finds the part of a mail that quotes an earlier one (what mail's reader
--             folds to `┃ quoted text · za`) and a mail's first line of its own text (a folded mail of a thread)
--   senders:  user/himalaya/senders.lua names senders, tallies them (most mails first) and groups one sender's
--             mail by the kind its subject's shape says, from made-up envelopes
--   kinds:    user/himalaya/senders.lua's kind puts made-up mail from senders that only send in the Feed, the
--             Paper trail or neither (alerts, people), an override by address winning, and groups a Feed list
--             by sender; the overrides file a new Mac starts with (config/machine/mail-kinds.lua) loads and holds
--             only { address, 'feed' | 'paper' | 'inbox' } lines
--   filters:  user/himalaya/filters.lua splits the views file's lines into filters and views, adds the filters'
--             terms to a place's search (none twice, an `or` search in parentheses), tests each term it knows on
--             made-up envelopes (nil for one it doesn't), recounts the senders' tally under filters and says
--             which lists leave the Feed and Paper trail out (the inbox's own, not a search or another list)
--   mentions: user/slack/mentions.lua turns @handle, @Name, @here and #channel in a message into Slack's markup
--             (not in code, an address or a link; a word that fits nobody comes back as a list) and back
--   gmail:    user/himalaya/gmail.lua URL-encodes the search that finds a mail by its Message-ID, for a Gmail
--             store's archive
--   completion: user/slack/complete.lua and user/himalaya/complete.lua: where an @, # or : and a To:, Cc: or Bcc:
--             line counts, what each offers, and the address book's order, from made-up data
--   later:    user/slack/later.lua, Slack's Later: the times it offers and reads, what is due and how late, and the
--             queue of messages on disk (add, list, update, claim once, release, finish, modes), in a throwaway state dir
--   waiting:  user/messages/waiting.lua finds who is waiting on you: whether a text asks, which Slack messages
--             and sent mails wait (made-up ones), the ages, the sidebar entry, and e's state file
--   alerts:   user/messages/alerts.lua says which messages are new to alert, the tmux badge, a notification's
--             title (several in one), and keeps each alert once (a throwaway state directory, nothing shown)
--   slack filters: user/slack/filters.lua tells a filter by its view's source (dms, channels, mentions), says
--             which lists they narrow (the unread and triage ones), keeps a conversation by its kind AND-ed with
--             mentions, switches dms and channels as one choice, and names the kind an unread list asks Slack for
local repo = arg[1]
local files = { unpack(arg, 2) }
local config = repo .. '/config/nvim'

local function problem(check, message) print(check .. ': ' .. message) end
local function count(check, n) print('count ' .. check .. ' ' .. n) end
local function read(path)
  local f = io.open(path)
  if not f then return nil end
  local text = f:read('*a')
  f:close()
  return text
end

-- syntax
for _, file in ipairs(files) do
  local ok, err = loadfile(repo .. '/' .. file)
  if not ok then problem('syntax', (err:gsub('^' .. vim.pesc(repo) .. '/', ''))) end
end
count('syntax', #files)

-- requires: module user.<name> lives in lua/user/<name>.lua or lua/user/<name>/init.lua (dots in the name are /)
local function module_file(module)
  local base = 'config/nvim/lua/' .. module:gsub('%.', '/')
  for _, candidate in ipairs({ base .. '.lua', base .. '/init.lua' }) do
    if vim.uv.fs_stat(repo .. '/' .. candidate) then return candidate end
  end
end
local required, seen, edges = {}, {}, 0
local function visit(file)
  if seen[file] then return end
  seen[file] = true
  local text = read(repo .. '/' .. file) or ''
  for module in text:gmatch("require%s*%(?%s*['\"](user%.[%w%._-]+)['\"]") do
    edges = edges + 1
    local target = module_file(module)
    -- user.hidden is gitignored and loaded with pcall, so it may be missing
    if target then visit(target) elseif module ~= 'user.hidden' then
      problem('requires', file .. ': require(\'' .. module .. '\'): no such file')
    end
  end
  for module in text:gmatch("pcall%(%s*require%s*,%s*['\"](user%.[%w%._-]+)['\"]") do
    local target = module_file(module)
    if target then visit(target) end
  end
  -- a module a plugin loads by name: blink.cmp's source providers (`module = 'user.slack.complete'`)
  for module in text:gmatch("module%s*=%s*['\"](user%.[%w%._-]+)['\"]") do
    local target = module_file(module)
    if target then
      edges = edges + 1
      visit(target)
    else
      problem('requires', file .. ': module = \'' .. module .. '\': no such file')
    end
  end
end
visit('config/nvim/init.lua')
for _, file in ipairs(files) do
  if not seen[file] and file:match('^config/nvim/lua/') and not file:match('/user/hidden/') then
    problem('requires', file .. ': nothing requires it, so nvim never loads it')
  end
end
count('requires', edges)

-- plugins: plugins.lua with lazy.nvim replaced by a stub that keeps the specs, and its bootstrap (a git clone
-- when lazy.nvim is missing) skipped
local specs
package.loaded['lazy'] = { setup = function(s) specs = s end }
local fs_stat = vim.uv.fs_stat
vim.uv.fs_stat = function() return { type = 'directory' } end
local ok, err = pcall(dofile, config .. '/lua/user/plugins.lua')
vim.uv.fs_stat = fs_stat
if not ok then
  problem('plugins', 'lua/user/plugins.lua: ' .. tostring(err))
  specs = {}
end

local known = {}
for _, key in ipairs({ 'dir', 'url', 'name', 'dev', 'dependencies', 'enabled', 'cond', 'priority', 'lazy', 'init',
  'opts', 'opts_extend', 'config', 'main', 'build', 'event', 'cmd', 'ft', 'keys', 'branch', 'tag', 'commit',
  'version', 'pin', 'submodules', 'optional', 'specs', 'module', 'import', 'virtual' }) do
  known[key] = true
end
-- a plugin's name, as lazy-lock.json keys it: its name, else the last part of its repo, url or dir
local function name_of(spec, source)
  return spec.name or (tostring(source):match('([^/]+)$'):gsub('%.git$', ''))
end
local plugins = { ['lazy.nvim'] = true }
local add_list
-- add_spec(spec): a plugin given as 'owner/repo' or as a table with the repo first and its options
local function add_spec(spec)
  if type(spec) == 'string' then
    plugins[name_of({}, spec)] = true
  elseif type(spec) == 'table' and type(spec[1]) == 'table' then
    add_list(spec)
  elseif type(spec) == 'table' then
    local source = spec[1] or spec.url or spec.dir
    for key in pairs(spec) do
      if type(key) == 'string' and not known[key] then
        problem('plugins', ('lua/user/plugins.lua: %s has the key %s, which lazy.nvim ignores'):format(source, key))
      end
    end
    plugins[name_of(spec, source)] = true
    if type(spec.dependencies) == 'table' then add_list(spec.dependencies) else add_spec(spec.dependencies) end
  end
end
-- add_list(list): the specs setup() gets, or a plugin's dependencies
add_list = function(list)
  for _, spec in ipairs(list) do add_spec(spec) end
end
add_list(specs)

local lock = vim.json.decode(read(config .. '/lazy-lock.json') or '{}')
local n = 0
for name in pairs(plugins) do
  n = n + 1
  if not lock[name] then
    problem('plugins', name .. ' is in plugins.lua but not pinned in lazy-lock.json: start nvim to pin it, then commit the lock')
  end
end
for name, entry in pairs(lock) do
  if not plugins[name] then
    problem('plugins', name .. ' is pinned in lazy-lock.json but not in plugins.lua: `:Lazy clean` drops it from the lock')
  elseif type(entry) ~= 'table' or not tostring(entry.commit):match('^%x+$') then
    problem('plugins', name .. ' in lazy-lock.json has no commit')
  end
end
count('plugins', n)

-- descs: every key the config binds (keymap.set, nvim_set_keymap, nvim_buf_set_keymap) has a desc in that call,
-- so the keys picker (;?) shows it. A local map(lhs, rhs, desc) wrapper passes as its own call has desc = desc.
-- call_at(text, open): the text of the call whose ( is at open, up to its matching ), skipping strings
local function call_at(text, open)
  local depth, i = 0, open
  while i <= #text do
    local c = text:sub(i, i)
    if c == "'" or c == '"' then
      local close = i
      repeat close = text:find(c, close + 1, true) until not close or text:sub(close - 1, close - 1) ~= '\\'
      i = close or #text
    elseif c == '(' then
      depth = depth + 1
    elseif c == ')' then
      depth = depth - 1
      if depth == 0 then return text:sub(open, i) end
    end
    i = i + 1
  end
  return text:sub(open)
end
local keys = 0
for _, file in ipairs(files) do
  if file:match('^config/nvim/') and not file:match('/user/hidden/') then
    local text = read(repo .. '/' .. file) or ''
    for _, pattern in ipairs({ 'keymap%.set%s*()%(', 'nvim_set_keymap%s*()%(', 'nvim_buf_set_keymap%s*()%(' }) do
      for open in text:gmatch(pattern) do
        keys = keys + 1
        local line = select(2, text:sub(1, open):gsub('\n', '')) + 1
        if not call_at(text, open):match('desc%s*=') then
          problem('descs', ('%s:%d: a key without a desc, so ;? doesn\'t show it'):format(file, line))
        end
        if not file:match('/keymaps%.lua$') then
          problem('keymaps', ('%s:%d: a key outside keymaps.lua: bind it in its keymaps.lua'):format(file, line))
        end
      end
    end
  end
end
count('descs', keys)
count('keymaps', keys)

-- internals: for each plugin in lazy-lock.json, the files of lua/user/ that require one of its submodules
-- (require('<module>.<sub>'), plainly or through pcall; the module is the plugin's name without .nvim or .lua).
-- More than one such file is a problem. A require of a name built at runtime isn't seen. These submodules are
-- public, as the plugins' docs show them, so any file may require them:
--   fzf-lua.actions            README, "Default actions" (FzfLua.actions is the same module)
--   fzf-lua.previewer.builtin  the fzf-lua wiki, "Advanced": a custom previewer extends its classes
--   nvim-tree.api              :help nvim-tree-api
--   conform.util               README, in formatters' options (root_file, find_executable)
local public = {
  ['fzf-lua.actions'] = true, ['fzf-lua.previewer.builtin'] = true, ['nvim-tree.api'] = true,
  ['conform.util'] = true,
}
local roots = {}
for name in pairs(lock) do table.insert(roots, (name:gsub('%.nvim$', ''):gsub('%.lua$', ''))) end
local users, internal = {}, 0 -- users[root][file] = true
for _, file in ipairs(files) do
  if file:match('^config/nvim/lua/user/') and not file:match('/user/hidden/') then
    local text = read(repo .. '/' .. file) or ''
    for _, pattern in ipairs({ "require%s*%(?%s*['\"]([%w%._-]+)['\"]",
      "pcall%(%s*require%s*,%s*['\"]([%w%._-]+)['\"]" }) do
      for module in text:gmatch(pattern) do
        for _, root in ipairs(roots) do
          if module:sub(1, #root + 1) == root .. '.' and not public[module] then
            internal = internal + 1
            users[root] = users[root] or {}
            users[root][file] = true
          end
        end
      end
    end
  end
end
for root, by in pairs(users) do
  local list = vim.tbl_keys(by)
  table.sort(list)
  if #list > 1 then
    problem('internals', ("%s's internal modules are required from %d files (%s): reach them from one"):format(
      root, #list, table.concat(list, ', ')))
  end
end
count('internals', internal)

-- views: the mail views setup_machine gives a new Mac, which nvim opens by account and name; a view of an
-- account that isn't in the shared config would never show, and a second one of a name could never be opened;
-- a fifth field is 'triage' (the list grouped by inbox_triage) or 'todo' (the view the sidebar's Triage section
-- lists after the groups), nothing else; a filter (mailbox '*') has no fifth field, the sidebar never opens it as
-- a list, and a search, without which switching it would change nothing
local accounts = {}
for name in (read(repo .. '/config/himalaya/config.toml') or ''):gmatch('%[accounts%.([%w_-]+)%]') do accounts[name] = true end
local views_file = 'config/machine/himalaya-views.lua'
local ok, views = pcall(dofile, repo .. '/' .. views_file)
local named = {}
if not ok or type(views) ~= 'table' then
  problem('views', views_file .. ': ' .. (ok and 'returns no list' or tostring(views)))
  views = {}
end
for i, v in ipairs(views) do
  local where = views_file .. ', view ' .. i
  if type(v) ~= 'table' or not (#v == 4 or (#v == 5 and (v[5] == 'triage' or v[5] == 'todo'))) then
    problem('views', where .. ": not { name, account, mailbox, search[, 'triage' | 'todo'] }")
  elseif v[3] == '*' and (#v ~= 4 or type(v[4]) ~= 'string' or vim.trim(v[4]) == '') then
    problem('views', where .. ' (' .. tostring(v[1]) .. "): a filter (mailbox '*') is { name, account, '*', search }, a search not empty")
  elseif not accounts[v[2]] then
    problem('views', where .. ' (' .. tostring(v[1]) .. '): no account ' .. tostring(v[2]) .. ' in config/himalaya/config.toml')
  elseif named[v[2] .. '/' .. v[1]] then
    problem('views', where .. ': ' .. v[2] .. ' has a view named ' .. v[1] .. ' already')
  else
    named[v[2] .. '/' .. v[1]] = true
  end
end

-- the Slack views a new Mac starts with: the repo can't name a workspace (each Mac has its own), so each is '*',
-- every workspace; a second one of a name could never be opened
local slack_file = 'config/machine/slack-views.lua'
local sok, slack = pcall(dofile, repo .. '/' .. slack_file)
local slack_named = {}
if not sok or type(slack) ~= 'table' then
  problem('views', slack_file .. ': ' .. (sok and 'returns no list' or tostring(slack)))
  slack = {}
end
for i, v in ipairs(slack) do
  local where = slack_file .. ', view ' .. i
  if type(v) ~= 'table' or #v ~= 3 or type(v[1]) ~= 'string' or type(v[3]) ~= 'string' then
    problem('views', where .. ': not { name, workspace, source }')
  elseif v[2] ~= '*' then
    problem('views', where .. ' (' .. v[1] .. "): the workspace isn't '*'; a Mac's own views go in its copy")
  elseif slack_named[v[1]] then
    problem('views', where .. ': a view named ' .. v[1] .. ' already')
  else
    slack_named[v[1]] = true
  end
end
count('views', #views + #slack)

-- unread: opening a mail marks nothing (no --seen), e and U mark read / unread one way, s stars and marks read;
-- a slip back to Gmail's archive on e or a toggle on U would make unread stop meaning not handled yet
do
  local mail = read(config .. '/lua/user/himalaya/mail.lua') or ''
  local keys = read(config .. '/lua/user/himalaya/keymaps.lua') or ''
  if mail:find("'%-%-seen'") then problem('unread', 'user/himalaya/mail.lua: a command with --seen marks a mail read') end
  for lhs, call in pairs({ e = 'mail%(%)%.mark%(true%)', U = 'mail%(%)%.mark%(false%)', s = 'mail%(%)%.star%(%)' }) do
    if not keys:find("'" .. lhs .. "', function%(%) " .. call) then
      problem('unread', 'user/himalaya/keymaps.lua: ' .. lhs .. ' is not bound to ' .. call:gsub('%%', ''))
    end
  end
  count('unread', 4)
end

-- nowait: the keys of mail's and Slack's lists and readers are bound nowait, so a key that starts a longer one
-- elsewhere (c and vim-abolish's cr, g/ and gc) acts at once instead of after 'timeoutlen'
do
  local n = 0
  for _, file in ipairs({ 'user/slack/keymaps.lua', 'user/himalaya/keymaps.lua' }) do
    local text = read(config .. '/lua/' .. file) or ''
    local l = 0
    for line in (text .. '\n'):gmatch('([^\n]*)\n') do
      l = l + 1
      if line:find('buffer = buf', 1, true) then
        n = n + 1
        if not line:find('nowait = true', 1, true) then problem('nowait', file .. ':' .. l .. ': a buffer key without nowait = true') end
      end
    end
  end
  count('nowait', n)
end

-- cache: user/messages/cache.lua keeps work messages in plain files, so it must make its directories mode 700
-- and its files 600 (fixing a directory that exists with a wider mode), give back what it was given, and drop
-- a corrupt file. Run against a throwaway cache directory (XDG_CACHE_HOME), never the real one.
do
  local base = vim.fn.tempname()
  vim.uv.os_setenv('XDG_CACHE_HOME', base)
  package.path = repo .. '/config/nvim/lua/?.lua;' .. package.path
  local ok, cache = pcall(require, 'user.messages.cache')
  if not ok then
    problem('cache', 'user/messages/cache.lua: ' .. tostring(cache))
  else
    local function mode(path)
      local stat = vim.uv.fs_stat(path)
      return stat and string.format('%o', bit.band(stat.mode, 511)) or 'missing'
    end
    local root = base .. '/nvim/messages'
    vim.fn.mkdir(root .. '/slack', 'p')
    vim.uv.fs_chmod(root .. '/slack', tonumber('755', 8)) -- an existing directory with a wider mode
    cache.put('slack', 'acme', 'list:unread', { rows = { 1, 2 } })
    vim.wait(2000, function() return #vim.fn.glob(root .. '/slack/acme/*.json', false, true) == 1 end)
    for _, dir in ipairs({ root, root .. '/slack', root .. '/slack/acme' }) do
      if mode(dir) ~= '700' then problem('cache', dir:sub(#base + 1) .. ' is mode ' .. mode(dir) .. ', not 700') end
    end
    local files = vim.fn.glob(root .. '/slack/acme/*.json', false, true)
    if #files ~= 1 then
      problem('cache', 'put wrote ' .. #files .. ' files, not 1')
    else
      if mode(files[1]) ~= '600' then problem('cache', 'a cached file is mode ' .. mode(files[1]) .. ', not 600') end
      local value, at = cache.get('slack', 'acme', 'list:unread')
      if not (type(value) == 'table' and value.rows and value.rows[2] == 2 and at) then
        problem('cache', 'get gives back something else than put was given')
      end
      vim.fn.writefile({ '{ not json' }, files[1])
      if cache.get('slack', 'acme', 'list:unread') ~= nil or vim.uv.fs_stat(files[1]) then
        problem('cache', 'a corrupt file is not ignored and removed')
      end
    end
    -- the lock: taken once, renewed by the nvim that holds it, refused while another process holds it, taken
    -- over when its pid is dead; mode 600
    if not cache.lock('slack', 'prefetch') then problem('cache', 'the lock is not taken the first time') end
    if mode(root .. '/slack/prefetch.lock') ~= '600' then problem('cache', 'the lock file is not mode 600') end
    if not cache.lock('slack', 'prefetch') then problem('cache', 'a lock this nvim holds is not renewed') end
    vim.fn.writefile({ '1 ' .. os.time() }, root .. '/slack/prefetch.lock')
    if cache.lock('slack', 'prefetch') then problem('cache', 'a lock another process holds is taken') end
    vim.fn.writefile({ '999999999 ' .. os.time() }, root .. '/slack/prefetch.lock')
    if not cache.lock('slack', 'prefetch') then problem('cache', 'a lock of a dead process is not taken over') end
    -- a lock another nvim took over is not ours to remove
    vim.fn.writefile({ '1 ' .. os.time() }, root .. '/slack/prefetch.lock')
    cache.unlock('slack', 'prefetch')
    if not vim.uv.fs_stat(root .. '/slack/prefetch.lock') then problem('cache', 'unlock removed a lock of another process') end
    -- a write to a deleted cache directory makes it again
    cache.clear()
    cache.put('slack', 'acme', 'again', { 1 })
    vim.wait(2000, function() return #vim.fn.glob(root .. '/slack/acme/*.json', false, true) == 1 end)
    if #vim.fn.glob(root .. '/slack/acme/*.json', false, true) ~= 1 then problem('cache', 'put after clear() wrote nothing') end
    cache.clear()
    if vim.uv.fs_stat(root) then problem('cache', 'clear() leaves the cache') end
  end
end
count('cache', 1)

-- triage: the sidebar's Triage section counts what inbox_triage left with triage.counts(keys): one count per
-- kind, a key without a suggestion (or with a broken one) as none, and its entries only for kinds above zero, in
-- the order read, task, decide, none. Run against a throwaway state directory (XDG_STATE_HOME), never the real one.
do
  local state = vim.fn.tempname()
  vim.uv.os_setenv('XDG_STATE_HOME', state)
  local ok, triage = pcall(require, 'user.messages.triage')
  if not ok then
    problem('triage', 'user/messages/triage.lua: ' .. tostring(triage))
  else
    local dir = state .. '/inbox-tasks/triage'
    vim.fn.mkdir(dir, 'p')
    for key, kind in pairs({ a = 'read', b = 'read', c = 'task', d = 'decide' }) do
      vim.fn.writefile({ vim.json.encode({ kind = kind, why = 'x' }) }, dir .. '/' .. key .. '.json')
    end
    vim.fn.writefile({ 'not json' }, dir .. '/broken.json')
    local counts = triage.counts({ 'a', 'b', 'c', 'd', 'e', 'broken' })
    if counts.read ~= 2 or counts.task ~= 1 or counts.decide ~= 1 or counts.none ~= 2 then
      problem('triage', 'triage.counts gave ' .. vim.inspect(counts) .. ', not 2 read, 1 task, 1 decide, 2 none')
    end
    local entries = triage.entries({ read = 0, task = 3, decide = 0, none = 1 }, function(kind) return kind end, function() end)
    if #entries ~= 2 or entries[1].id ~= 'task' or entries[1].badge ~= '3' or entries[2].id ~= 'none' then
      problem('triage', 'triage.entries lists a kind at zero or out of order')
    end
  end
end
count('triage', 1)

-- thread: mail's reader shows a thread with its older mails folded to their first line and each reply's quote of
-- the mail before folded (docs/himalaya.md, "Reading mail"); user/messages/markdown.lua says which blocks are that
-- quote (a quoted run that starts with "On … wrote:" or ends the mail; not a line quoted in the middle to answer
-- it) and which is the first line of the mail's own text. Made-up mail, no himalaya.
do
  local ok, markdown = pcall(require, 'user.messages.markdown')
  if not ok then
    problem('thread', 'user/messages/markdown.lua: ' .. tostring(markdown))
  else
    local function expect(what, got, want)
      if not vim.deep_equal(got, want) then problem('thread', what .. ' gave ' .. vim.inspect(got) .. ', not ' .. vim.inspect(want)) end
    end
    local function runs(text, plain)
      local blocks = markdown.blocks(text, plain)
      local out = {}
      for from, to in pairs(markdown.quoted(blocks)) do
        local kinds = {}
        for i = from, to do table.insert(kinds, blocks[i].kind) end
        table.insert(out, table.concat(kinds, ' '))
      end
      return out
    end
    -- a reply: its text, then who wrote, then the quote
    local reply = 'Sure, 12:30 works.\n\nOn Thu, 4 Dec 2026 at 18:02, Ada Lindqvist <ada@example.com> wrote:\n> Hi Max,\n>\n> lunch?\n'
    expect('quoted of a reply', runs(reply, true), { 'head line blank line' })
    expect('first_line of a reply', markdown.first_line(markdown.blocks(reply, true), true), 'Sure, 12:30 works.')
    -- a line quoted in the middle to answer it stays; a quote that ends the mail without a head is folded
    local inline = 'About this:\n\n> the deadline is Friday\n\nFriday is fine.\n\n> old text\n> more\n'
    expect('quoted in the middle and at the end', runs(inline, true), { 'line line' })
    -- Markdown: the markup drawn as plain text, a quote at the start skipped
    expect('first_line of Markdown', markdown.first_line(markdown.blocks('> quoted\n\n**Great**, see [you](https://example.com) then'), false),
      'Great, see you then')
    expect('first_line of nothing', markdown.first_line(markdown.blocks('> only a quote'), false), '')
  end
end
count('thread', 1)

-- senders: user/himalaya/senders.lua reads a sender and the kind of mail from the envelopes alone (the sidebar's
-- Senders section and a sender's list grouped by type): tally's order and unread counts, sender_name's forms,
-- types' groups for a service (colon kinds, numbered invoices, singles to other), for a person (a thread) and
-- for a sender whose every mail differs (one group, no heading). Made-up mail, no himalaya.
do
  local ok, senders = pcall(require, 'user.himalaya.senders')
  if not ok then
    problem('senders', 'user/himalaya/senders.lua: ' .. tostring(senders))
  else
    local function env(email, name, subject, seen)
      return { from = { { email = email, name = name } }, subject = subject, flags = seen and { { iana = 'seen' } } or {} }
    end
    local function said(groups, envs)
      local out = {}
      for _, g in ipairs(groups) do
        local subjects = {}
        for i = g.from, g.to do table.insert(subjects, envs[i].subject) end
        table.insert(out, (g.label or '-') .. ': ' .. table.concat(subjects, ' / '))
      end
      return table.concat(out, ' | ')
    end
    local function expect(what, got, want)
      if got ~= want then problem('senders', what .. ' gave ' .. vim.inspect(got) .. ', not ' .. vim.inspect(want)) end
    end
    -- sender_name: a person shortened, a company whole, a handle as a name, a sending address by its domain
    expect('sender_name of a person', senders.sender_name({ name = 'Ada Lindqvist', email = 'ada@example.com' }), 'Ada L.')
    expect('sender_name of a company', senders.sender_name({ name = 'Northwind Billing', email = 'billing@example.com' }),
      'Northwind Billing')
    expect('sender_name via a group', senders.sender_name({ name = "'Harbor CI' via builds", email = 'ci@example.com' }),
      'Harbor CI')
    expect('sender_name of a handle', senders.sender_name({ email = 'ada.lindqvist@example.com' }), 'Ada L.')
    expect('sender_name of a no-reply', senders.sender_name({ email = 'no-reply@mail.example.com' }), 'Example')
    -- tally: most mails first, then most unread, then by name; one entry per address whatever its case
    local all = {
      env('ci@example.com', 'Harbor CI', 'a', true), env('CI@example.com', 'Harbor CI', 'b', true),
      env('ci@example.com', 'Harbor CI', 'c', true), env('ada@example.com', 'Ada Lindqvist', 'd'),
      env('cal@example.com', 'Calendar', 'e'), env('ada@example.com', 'Ada Lindqvist', 'f', true),
      env('bill@example.com', 'Billing', 'g'),
    }
    local tally = senders.tally(all)
    local order = vim.tbl_map(function(s) return s.email .. ' ' .. s.unread .. '/' .. s.total end, tally)
    expect('tally', table.concat(order, ', '),
      'ci@example.com 0/3, ada@example.com 1/2, bill@example.com 1/1, cal@example.com 1/1')
    -- types: a service's kinds
    local ci = {
      env('ci@example.com', 'Harbor CI', 'Run failed: deploy on main (4f2c1d)'),
      env('ci@example.com', 'Harbor CI', 'Your invoice 2026-114 is ready'),
      env('ci@example.com', 'Harbor CI', 'Run fixed: deploy on main'),
      env('ci@example.com', 'Harbor CI', 'Run failed: deploy on main (9a01bb)'),
      env('ci@example.com', 'Harbor CI', 'Your plan renews on 1 January'),
      env('ci@example.com', 'Harbor CI', 'Your invoice 2026-113 is ready'),
      env('ci@example.com', 'Harbor CI', 'Welcome to Harbor'),
    }
    expect('types of a service', said(senders.types(ci), ci),
      'Run failed: deploy on main …: Run failed: deploy on main (4f2c1d) / Run failed: deploy on main (9a01bb)'
      .. ' | Your invoice … is ready: Your invoice 2026-114 is ready / Your invoice 2026-113 is ready'
      .. ' | other: Run fixed: deploy on main / Your plan renews on 1 January / Welcome to Harbor')
    -- a tag in brackets is the kind, unless every mail has the same one
    local cloud = {
      env('alerts@example.com', 'Cloud', '[Action Required] Rotate your keys'),
      env('alerts@example.com', 'Cloud', '[Reminder] [Action Required] Update the agent'),
      env('alerts@example.com', 'Cloud', 'Action required: card expires'),
      env('alerts@example.com', 'Cloud', '[Billing-42] Usage report'),
    }
    expect('types of tags', said(senders.types(cloud), cloud),
      'Action Required: [Action Required] Rotate your keys / [Reminder] [Action Required] Update the agent'
      .. ' / Action required: card expires | other: [Billing-42] Usage report')
    -- a person: one subject is one thread, whatever its reply marks
    local ada = {
      env('ada@example.com', 'Ada Lindqvist', 'Re: Lunch on Friday?'),
      env('ada@example.com', 'Ada Lindqvist', 'Slides for the review'),
      env('ada@example.com', 'Ada Lindqvist', 'Lunch on Friday?'),
    }
    expect('types of a person', said(senders.types(ada), ada),
      'Lunch on Friday?: Re: Lunch on Friday? / Lunch on Friday? | other: Slides for the review')
    -- every mail its own kind: one group without a label, the order kept
    local news = {
      env('news@example.com', 'Northwind', 'Five ideas for winter'),
      env('news@example.com', 'Northwind', 'Last chance: the sale ends'),
      env('news@example.com', 'Northwind', 'Meet the team'),
    }
    expect('types of singles', said(senders.types(news), news),
      '-: Five ideas for winter / Last chance: the sale ends / Meet the team')
  end
end
count('senders', 1)

-- kinds: the Feed and the Paper trail (docs/himalaya.md, "Going through a mailbox") are mail from senders that
-- only send, sorted by senders.kind from the envelope alone; a receipt in the Feed or an alert out of the inbox
-- would hide what needs you. Made-up mail of each kind, in English, German and Dutch, no himalaya; then the
-- overrides file a new Mac starts with.
do
  local ok, senders = pcall(require, 'user.himalaya.senders')
  if not ok then
    problem('kinds', 'user/himalaya/senders.lua: ' .. tostring(senders))
  else
    local cases = {
      -- paper trail
      { 'orders@shop.example.com', 'Your order #1234 has shipped', 'paper' },
      { 'billing-noreply@cloud.example.com', 'Your invoice 2026-11 is ready', 'paper' },
      { 'no-reply@pay.example.com', 'Receipt for your payment to Northwind', 'paper' },
      { 'noreply@air.example.com', 'Your booking confirmation: Berlin to Lisbon', 'paper' },
      { 'service@bank.example.com', 'Your November statement is ready', 'paper' },
      { 'no-reply@docs.example.com', 'Your export is ready', 'paper' },
      { 'service@bank.example.com', 'Ihre Rechnung für November', 'paper' },
      { 'noreply@shop.example.com', 'Bestellbestätigung 4471', 'paper' },
      { 'versand-noreply@shop.example.com', 'Ihre Lieferung kommt heute', 'paper' },
      { 'noreply@winkel.example.com', 'Uw factuur van december', 'paper' },
      { 'noreply@winkel.example.com', 'Bevestiging van je bestelling 5531', 'paper' },
      { 'no-reply@pay.example.com', 'Betaling ontvangen', 'paper' },
      -- feed
      { 'news@northwind.example.com', 'Five ideas for winter', 'feed' },
      { 'digest-noreply@forum.example.com', 'Your weekly digest', 'feed' },
      { 'updates@product.example.com', "What's new in December", 'feed' },
      { 'news@shop.example.com', 'Free shipping on all orders this weekend', 'feed' },
      { 'marketing@shop.example.com', '20% off your next order', 'feed' },
      { 'newsletter@shop.example.com', 'Unser Angebot der Woche', 'feed' },
      -- alerts: neither
      { 'no-reply@accounts.example.com', 'Security alert: new sign-in from Mac', nil },
      { 'noreply@login.example.com', 'Your verification code is 482913', nil },
      { 'no-reply@login.example.com', '482913 is your Example code', nil },
      { 'notifications@tracker.example.com', 'Ada mentioned you in PROJ-12', nil },
      { 'builds-noreply@ci.example.com', 'Run failed: deploy on main (4f2c1d)', nil },
      { 'alerts@monitor.example.com', '[FIRING] api latency above 2 s', nil },
      { 'no-reply@pay.example.com', 'Your payment failed', nil },
      { 'calendar-notification@example.com', 'Invitation: Review @ Fri 5 Dec 14:00', nil },
      { 'billing@cloud.example.com', 'Action required: your card expires', nil },
      { 'news@shop.example.com', 'Your offer expires tonight: 30% off', 'feed' },
      { 'no-reply@accounts.example.com', 'Neue Anmeldung bei deinem Konto', nil },
      { 'noreply@bank.example.com', 'Wijziging van je wachtwoord', nil },
      -- a person: never, whatever the subject
      { 'ada@example.com', 'Invoice for the workshop', nil },
    }
    for _, c in ipairs(cases) do
      local got = senders.kind({ from = { { email = c[1] } }, subject = c[2] })
      if got ~= c[3] then
        problem('kinds', ('kind of %s "%s" gave %s, not %s'):format(c[1], c[2], tostring(got), tostring(c[3])))
      end
    end
    -- an override by address wins, whatever its case; 'inbox' keeps it out of both
    local over = { ['news@northwind.example.com'] = 'inbox', ['ada@example.com'] = 'paper', ['orders@shop.example.com'] = 'feed' }
    for _, c in ipairs({ { 'News@Northwind.example.com', 'Five ideas', nil }, { 'ada@example.com', 'Hi', 'paper' },
      { 'orders@shop.example.com', 'Your order has shipped', 'feed' } }) do
      local got = senders.kind({ from = { { email = c[1] } }, subject = c[2] }, over)
      if got ~= c[3] then problem('kinds', 'override of ' .. c[1] .. ' gave ' .. tostring(got) .. ', not ' .. tostring(c[3])) end
    end
    -- a mail that answers you stays in the inbox: an In-Reply-To, or Re:/AW:/Antw: to your address
    local me = function(a) return (a.email or ''):lower() == 'me@example.com' end
    local function reply(subject, extra) return vim.tbl_extend('force', { from = { { email = 'service@bank.example.com' } },
      to = { { email = 'me@example.com' } }, subject = subject }, extra or {}) end
    for _, c in ipairs({
      { 'Re: your ticket', reply('Re: your ticket'), nil },
      { 'AW: Ihre Anfrage', reply('AW: Ihre Anfrage'), nil },
      { 'Antw: Uw vraag', reply('Antw: Uw vraag'), nil },
      { 'In-Reply-To', reply('Your statement is ready', { inReplyTo = { 'abc@x' } }), nil },
      { 'Re: to somebody else', reply('Re: your question', { to = { { email = 'other@example.com' } } }), 'feed' },
      { 'not a reply', reply('Your statement is ready'), 'paper' },
      { 'Fwd is no answer', reply('Fwd: Your statement is ready'), 'paper' },
    }) do
      local got = senders.kind(c[2], nil, me)
      if got ~= c[3] then problem('kinds', 'reply case "' .. c[1] .. '" gave ' .. tostring(got) .. ', not ' .. tostring(c[3])) end
    end
    if senders.kind(reply('Re: your question')) ~= 'feed' then problem('kinds', 'without an address of yours, Re: alone is no answer') end
    -- the kinds file is data: a crafted address is text, nothing in the file runs
    local evil = [[x\', os.execute("touch pwned")}, --"@evil.com]]
    local lines = senders.kinds_rewrite({ '-- a comment', 'return {', "  { 'ada@example.com', 'feed' },", '}' }, evil:lower(), 'feed')
    local file = vim.fn.tempname()
    vim.fn.writefile(lines or {}, file)
    local entries = senders.load_kinds(file)
    if not (entries and #entries == 2 and entries[2][1] == evil:lower() and entries[2][2] == 'feed') then
      problem('kinds', 'a crafted address did not round-trip through the kinds file: ' .. vim.inspect(entries))
    end
    -- and putting the same address again replaces its line, whichever way the line was written
    local again = senders.kinds_rewrite(lines, evil:lower(), 'paper')
    vim.fn.writefile(again or {}, file)
    entries = senders.load_kinds(file)
    if not (entries and #entries == 2 and entries[2][2] == 'paper') then problem('kinds', 'rewriting a crafted address gave ' .. vim.inspect(entries)) end
    -- a file that tries to run code is refused, and runs none of it
    local marker = vim.fn.tempname()
    vim.fn.writefile({ 'return { { "a@b.c", "feed" }, (io.open("' .. marker .. '", "w") or {write=function() end}):write("x") and {} }' }, file)
    local code_entries, why = senders.load_kinds(file)
    if vim.uv.fs_stat(marker) then problem('kinds', 'the kinds file ran code (io.open)') end
    if code_entries then problem('kinds', 'a kinds file calling io.open was accepted') end
    vim.fn.writefile({ 'return { { 1, "feed" }, { "ok@x.y", "nope" }, { "fine@x.y", "inbox" } }' }, file)
    entries = senders.load_kinds(file)
    if not (entries and #entries == 1 and entries[1][1] == 'fine@x.y') then problem('kinds', 'bad entries not skipped: ' .. vim.inspect(entries)) end
    -- by_sender: the sender of the newest mail first, each sender's mail together, newest first
    local envs = {}
    for _, e in ipairs({ { 'a@example.com', '1' }, { 'b@example.com', '2' }, { 'a@example.com', '3' }, { 'c@example.com', '4' } }) do
      table.insert(envs, { from = { { email = e[1], name = 'Sender ' .. e[1]:sub(1, 1):upper() } }, subject = e[2] })
    end
    local groups = senders.by_sender(envs)
    local shown = {}
    for _, g in ipairs(groups) do
      local subjects = {}
      for i = g.from, g.to do table.insert(subjects, envs[i].subject) end
      table.insert(shown, g.label .. ': ' .. table.concat(subjects, ' '))
    end
    if table.concat(shown, ' | ') ~= 'Sender A: 1 3 | Sender B: 2 | Sender C: 4' then
      problem('kinds', 'by_sender gave ' .. table.concat(shown, ' | '))
    end
  end
  local file = 'config/machine/mail-kinds.lua'
  local fok, kinds = pcall(dofile, repo .. '/' .. file)
  if not fok or type(kinds) ~= 'table' then
    problem('kinds', file .. ': ' .. (fok and 'returns no list' or tostring(kinds)))
  else
    for i, k in ipairs(kinds) do
      if type(k) ~= 'table' or type(k[1]) ~= 'string' or not k[1]:find('@') or
          not (k[2] == 'feed' or k[2] == 'paper' or k[2] == 'inbox') then
        problem('kinds', file .. ', line ' .. i .. ": not { address, 'feed' | 'paper' | 'inbox' }")
      end
    end
  end
end
count('kinds', 1)

-- filters: user/himalaya/filters.lua, the pure part of mail's filters (the sidebar's switches): split (a '*'
-- line is a filter, any other a view, in the file's order), compose (terms added once, an or-search wrapped),
-- test of each term it reads on made-up envelopes against a fixed now (nil for a term it can't read, and for
-- has:attachment on an envelope that doesn't say), keep, and the senders' tally recounted over what keep leaves.
do
  local ok, filters = pcall(require, 'user.himalaya.filters')
  local sok, senders = pcall(require, 'user.himalaya.senders')
  if not ok or not sok then
    problem('filters', 'user/himalaya/filters.lua or senders.lua: ' .. tostring(ok and senders or filters))
  else
    local function expect(what, got, want)
      if not vim.deep_equal(got, want) then problem('filters', what .. ' gave ' .. vim.inspect(got) .. ', not ' .. vim.inspect(want)) end
    end
    -- split: '*' lines are filters, the rest views, each in order
    local fs, vs = filters.split({ { 'unread', 'a', '*', 'is:unread' }, { 'todo', 'a', 'archive', 'is:flagged', 'todo' },
      { 'starred', 'a', '*', 'is:flagged' }, { 'services', 'a', 'INBOX.Services', 'is:unread' } })
    expect('split filters', vim.tbl_map(function(v) return v[1] end, fs), { 'unread', 'starred' })
    expect('split views', vim.tbl_map(function(v) return v[1] end, vs), { 'todo', 'services' })
    expect('split of an old file', #(filters.split({ { 'unread', 'a', 'inbox', 'is:unread' } })), 0)
    -- compose: the place's search first, each new term once, an or-search in ( )
    expect('compose a sender', filters.compose('from:ci@example.com', { 'is:unread' }), 'from:ci@example.com is:unread')
    expect('compose two', filters.compose('from:ci@example.com', { 'is:unread', 'has:attachment date:2w' }),
      'from:ci@example.com is:unread has:attachment date:2w')
    expect('compose no term twice', filters.compose('is:unread', { 'is:unread', 'IS:UNREAD is:flagged' }), 'is:unread is:flagged')
    expect('compose a mailbox', filters.compose(nil, { 'is:flagged' }), 'is:flagged')
    expect('compose nothing', filters.compose(nil, {}), nil)
    expect('compose an or', filters.compose('from:a or from:b', { 'is:unread' }), '(from:a or from:b) is:unread')
    expect('compose a phrase', filters.compose('"weekly sync"', { 'is:unread' }), '"weekly sync" is:unread')
    -- test: each term on envelopes, against a fixed now (local noon, 2026-12-04)
    local now = os.time({ year = 2026, month = 12, day = 4, hour = 12 })
    local function iso(t) return os.date('!%Y-%m-%dT%H:%M:%SZ', t) end
    local function env(flags, days, attach)
      local f = {}
      for _, name in ipairs(flags) do table.insert(f, { iana = name }) end
      return { from = { { email = 'ci@example.com', name = 'Harbor CI' } }, flags = f, date = iso(now - days * 86400), hasAttachment = attach }
    end
    local new, seen, star = env({}, 1, true), env({ 'seen' }, 3, false), env({ 'seen', 'flagged' }, 20)
    expect('is:unread', { filters.test('is:unread', new, now), filters.test('is:unread', seen, now) }, { true, false })
    expect('is:read', filters.test('is:read', seen, now), true)
    expect('is:flagged', { filters.test('is:flagged', star, now), filters.test('is:flagged', new, now) }, { true, false })
    expect('has:attachment', { filters.test('has:attachment', new, now), filters.test('has:attachment', seen, now) }, { true, false })
    expect('has:attachment unknown', filters.test('has:attachment', star, now), nil)
    expect('date:2w', { filters.test('date:2w', seen, now), filters.test('date:2w', star, now) }, { true, false })
    expect('date:2d', { filters.test('date:2d', new, now), filters.test('date:2d', seen, now) }, { true, false })
    expect('date:1mo', filters.test('date:1mo', star, now), true)
    expect('date:today', { filters.test('date:today', env({}, 0), now), filters.test('date:today', new, now) }, { true, false })
    expect('date:yesterday', filters.test('date:yesterday', new, now), true)
    expect('date: a month', filters.test('date:2026-11', star, now), true)
    expect('a negated term', filters.test('-is:unread', seen, now), true)
    expect('two terms', filters.test('is:unread date:2d', new, now), true)
    expect('from: is not tested', filters.test('from:ci@example.com', new, now), nil)
    expect('a word is not tested', filters.test('is:unread invoice', new, now), nil)
    expect('a range is not tested', filters.test('date:2026-11..', new, now), nil)
    expect('testable', { filters.testable('is:unread date:2w -is:flagged'), filters.testable('tag:work') }, { true, false })
    -- sets_aside: the inbox's own lists leave the Feed and Paper trail out, a search and the other lists don't
    local places = {
      { { inbox = true }, true }, { { inbox = true, query = 'is:unread', view = 'is:unread' }, true },
      { { inbox = true, kind = 'triage', query = 'is:unread', view = 'is:unread' }, true },
      { { inbox = true, query = 'from:ada@example.com' }, false },
      { { inbox = true, kind = 'triage', query = 'invoice' }, false },
      { { inbox = true, kind = 'sender', query = 'from:news@example.com', view = 'from:news@example.com' }, false },
      { { inbox = true, kind = 'feed' }, false }, { { inbox = true, kind = 'paper' }, false },
      { { inbox = false }, false }, { { inbox = true, query = 'is:flagged', view = 'is:flagged' }, false },
    }
    for i, p in ipairs(places) do expect('sets_aside of place ' .. i, filters.sets_aside(p[1]), p[2]) end
    -- keep and the recount: the senders of what the filters leave, each counted over it
    local mails = senders.facts({
      env({}, 1), env({ 'seen' }, 2), env({ 'seen' }, 3),
      { from = { { email = 'ada@example.com', name = 'Ada Lindqvist' } }, flags = {}, date = iso(now - 86400), subject = 'x' },
      { from = { { email = 'bill@example.com', name = 'Billing' } }, flags = { { iana = 'seen' } }, date = iso(now - 30 * 86400) },
    })
    expect('facts keep the subject', mails[4].subject, 'x')
    expect('facts keep no Cc', mails[4].cc, nil)
    expect('keep', #filters.keep(mails, { 'is:unread' }, now), 2)
    expect('keep of an untestable filter', filters.keep(mails, { 'from:ada' }, now), nil)
    local function said(tally) return vim.tbl_map(function(s) return s.email .. ' ' .. s.unread .. '/' .. s.total end, tally) end
    expect('the tally', said(senders.tally(mails)), { 'ci@example.com 1/3', 'ada@example.com 1/1', 'bill@example.com 0/1' })
    expect('the tally under unread', said(senders.tally(filters.keep(mails, { 'is:unread' }, now))),
      { 'ada@example.com 1/1', 'ci@example.com 1/1' })
    expect('the tally under last 2 weeks', said(senders.tally(filters.keep(mails, { 'date:2w' }, now))),
      { 'ci@example.com 1/3', 'ada@example.com 1/1' })
  end
end
count('filters', 1)

-- slack filters: user/slack/filters.lua, the pure part of Slack's filters (the sidebar's switches): a view is a
-- filter by its source (dms, channels, mentions), split keeps the file's order, which lists they narrow (unread
-- and triage, not a conversation's own), a conversation kept by its kind AND-ed with mentions, flip switching one
-- on or off with dms and channels as one choice (its argument left alone), and the kind and --types an unread
-- list asks Slack for.
do
  local ok, filters = pcall(require, 'user.slack.filters')
  if not ok then
    problem('slack filters', 'user/slack/filters.lua: ' .. tostring(filters))
  else
    local function expect(what, got, want)
      if not vim.deep_equal(got, want) then problem('slack filters', what .. ' gave ' .. vim.inspect(got) .. ', not ' .. vim.inspect(want)) end
    end
    expect('is_filter', vim.tbl_map(filters.is_filter, { 'dms', 'channels', ' mentions ', 'unread', 'triage', 'saved',
      'threads', '#dms', 'from:@dms' }), { true, true, true, false, false, false, false, false, false })
    local fs, vs = filters.split({ { 'unread', '*', 'unread' }, { 'DMs', '*', 'dms' }, { name = 'todo', ws = 'a', source = 'saved' },
      { name = 'mentions', ws = 'a', source = 'mentions' }, { 'channels', '*', 'channels' } })
    expect('split filters', vim.tbl_map(function(v) return v[1] or v.name end, fs), { 'DMs', 'mentions', 'channels' })
    expect('split views', vim.tbl_map(function(v) return v[1] or v.name end, vs), { 'unread', 'todo' })
    expect('takes', vim.tbl_map(filters.takes, { 'unread', 'triage', 'channel', 'saved', 'search', 'threads' }),
      { true, true, false, false, false, false })
    local dm, dm_at, ch, ch_at = { dm = true, mentions = 0 }, { dm = true, mentions = 2 }, { dm = false, mentions = 0 }, { dm = false, mentions = 1 }
    local function left(on) return vim.tbl_map(function(c) return filters.passes(c, on) end, { dm, dm_at, ch, ch_at }) end
    expect('passes with none on', left({}), { true, true, true, true })
    expect('passes dms', left({ dms = true }), { true, true, false, false })
    expect('passes channels', left({ channels = true }), { false, false, true, true })
    expect('passes mentions', left({ mentions = true }), { false, true, false, true })
    expect('passes dms and mentions', left({ dms = true, mentions = true }), { false, true, false, false })
    -- a switch: on, off again; DMs and channels are one choice, mentions goes with either
    local set = { dms = true, mentions = true }
    expect('flip on', filters.flip({}, 'mentions'), { mentions = true })
    expect('flip off', filters.flip(set, 'mentions'), { dms = true })
    expect('flip to the other kind', filters.flip(set, 'channels'), { channels = true, mentions = true })
    expect('flip back', filters.flip({ channels = true }, 'dms'), { dms = true })
    expect('flip of nothing', filters.flip(nil, 'dms'), { dms = true })
    expect('flip leaves its argument', set, { dms = true, mentions = true })
    -- what an unread list asks Slack for: the kind alone, group DMs with the DMs
    expect('kind', { filters.kind({ dms = true, mentions = true }) or 'none', filters.kind({ channels = true }) or 'none',
      filters.kind({ mentions = true }) or 'none', filters.kind(nil) or 'none' }, { 'dms', 'channels', 'none', 'none' })
    expect('types', { filters.types({ dms = true }) or 'none', filters.types({ channels = true, mentions = true }) or 'none',
      filters.types({ mentions = true }) or 'none', filters.types(nil) or 'none' }, { 'dms,groups', 'channels', 'none', 'none' })
  end
end
count('slack filters', 1)

-- sidebar: the pure helpers of user/messages/sidebar.lua, which mail's and Slack's sidebar share for a section's
-- order (o) and search (g/): next_order wraps and takes an unknown name for the default, matches is smart-case
-- (a capital in the query makes it exact), narrow keeps the order, sort by comparators is stable, and view reads
-- an order back from the state file (a missing, broken or stale one meaning the default, the search being empty).
-- Run against a throwaway state directory (XDG_STATE_HOME), never the real one.
do
  local state = vim.fn.tempname()
  vim.uv.os_setenv('XDG_STATE_HOME', state)
  local ok, bars = pcall(require, 'user.messages.sidebar')
  if not ok then
    problem('sidebar', 'user/messages/sidebar.lua: ' .. tostring(bars))
  else
    local function expect(what, got, want)
      if not vim.deep_equal(got, want) then problem('sidebar', what .. ' gave ' .. vim.inspect(got) .. ', not ' .. vim.inspect(want)) end
    end
    local orders = { 'most mail', 'most unread', 'name' }
    expect('next_order', bars.next_order(orders, 'most mail'), 'most unread')
    expect('next_order wraps', bars.next_order(orders, 'name'), 'most mail')
    expect('next_order of an unknown name', bars.next_order(orders, 'newest'), 'most unread')
    expect('matches ignores case', bars.matches('Ada Lindqvist', 'ada'), true)
    expect('matches with a capital is exact', bars.matches('Ada Lindqvist', 'ADA'), false)
    expect('matches with a capital finds it', bars.matches('Ada Lindqvist', 'Lind'), true)
    expect('matches is not a pattern', bars.matches('a.c', 'a.c') and not bars.matches('abc', 'a.c'), true)
    expect('matches nothing', bars.matches('Ada', 'zz'), false)
    expect('matches with no query', bars.matches('Ada', ''), true)
    local list = { { n = 'Jira', u = 2 }, { n = 'ada', u = 5 }, { n = 'Jenkins', u = 2 }, { n = 'bob', u = 5 } }
    local function names(l) return vim.tbl_map(function(x) return x.n end, l) end
    expect('narrow keeps the order', names(bars.narrow(list, 'j', function(x) return x.n end)), { 'Jira', 'Jenkins' })
    expect('narrow to nothing', #bars.narrow(list, 'zz', function(x) return x.n end), 0)
    expect('sort by unread keeps ties in order', names(bars.sort(list, { bars.by(function(x) return x.u end, true) })),
      { 'ada', 'bob', 'Jira', 'Jenkins' })
    expect('sort by two keys', names(bars.sort(list, { bars.by(function(x) return x.u end), bars.by(function(x) return x.n:lower() end) })),
      { 'Jenkins', 'Jira', 'ada', 'bob' })
    expect('sort leaves the list alone', names(list), { 'Jira', 'ada', 'Jenkins', 'bob' })
    -- view: defaults without a file; the file's order when the section still has it
    expect('view without a file', bars.view('mail', 'senders\0a', orders), { order = 'most mail', search = '' })
    vim.fn.mkdir(state .. '/nvim/messages', 'p')
    -- the module reads its file once, so the file is tried through a fresh copy of it
    local function fresh(text)
      vim.fn.writefile({ text }, state .. '/nvim/messages/sidebar.json')
      package.loaded['user.messages.sidebar'] = nil
      return require('user.messages.sidebar')
    end
    local kept = fresh(vim.json.encode({ mail = { ['senders\0a'] = 'name' } }))
    expect('view reads the kept order', kept.view('mail', 'senders\0a', orders).order, 'name')
    expect('view of another account', kept.view('mail', 'senders\0b', orders).order, 'most mail')
    expect('view of an order the section lost', kept.view('mail', 'senders\0a', { 'x', 'y' }).order, 'x')
    expect('view of a broken file', fresh('not json {').view('mail', 'senders\0a', orders).order, 'most mail')
    expect('view of a file of the wrong shape', fresh('[1, 2]').view('mail', 'senders\0a', orders).order, 'most mail')
  end
end
count('sidebar', 1)

-- mentions: user/slack/mentions.lua turns what you type into Slack's markup (a handle, a full name or a first name
-- only one person has, @here, #channel; not code, not an address or a link, not a word that fits nobody or two
-- people, which comes back as a list) and back again. Made-up people and channels, no slackcli.
do
  local ok, mentions = pcall(require, 'user.slack.mentions')
  if not ok then
    problem('mentions', 'user/slack/mentions.lua: ' .. tostring(mentions))
  else
    local function expect(what, got, want)
      if not vim.deep_equal(got, want) then problem('mentions', what .. ' gave ' .. vim.inspect(got) .. ', not ' .. vim.inspect(want)) end
    end
    local people = {
      { id = 'U1', name = 'ada.l', real_name = 'Ada Lindqvist' },
      { id = 'U2', name = 'bo', real_name = 'Bo Nyström' },
      { id = 'U3', name = 'cye', real_name = 'Cy Ek' },
      { id = 'U4', name = 'cyd', real_name = 'Cy Dahl' },
    }
    local channels = { { id = 'C1', name = 'deploys' }, { id = 'C2', name = 'dev-ops' } }
    local function conv(text)
      local out, missed = mentions.to_slack(text, people, channels)
      return { out, missed }
    end
    expect('a handle', conv('thanks @ada.l!'), { 'thanks <@U1>!', {} })
    expect('a handle before a full stop', conv('ask @bo.'), { 'ask <@U2>.', {} })
    expect('a full name', conv('@Ada Lindqvist can you look?'), { '<@U1> can you look?', {} })
    expect('a first name', conv('hi @Ada and @bo'), { 'hi <@U1> and <@U2>', {} })
    expect('a name with an accent', conv('@Bo Nyström'), { '<@U2>', {} })
    expect('a first name two people share', conv('@cy see'), { '@cy see', { '@cy (more than one)' } })
    expect('a handle beats a first name', conv('@cyd'), { '<@U4>', {} })
    expect('nobody', conv('@zed and #nowhere'), { '@zed and #nowhere', { '@zed', '#nowhere' } })
    expect('here', conv('@here and @channel'), { '<!here> and <!channel>', {} })
    expect('a channel', conv('see #deploys, #dev-ops.'), { 'see <#C1>, <#C2>.', {} })
    expect('an address', conv('mail ada@example.com'), { 'mail ada@example.com', {} })
    expect('a fragment', conv('https://example.com/a#deploys and (#deploys)'),
      { 'https://example.com/a#deploys and (<#C1>)', {} })
    expect('a number', conv('issue #123 and 5 @ 3'), { 'issue #123 and 5 @ 3', {} })
    expect('code', conv('`@ada.l` and ```\n@bo\n``` then @bo'), { '`@ada.l` and ```\n@bo\n``` then <@U2>', {} })
    expect('slack markup', conv('<@U9> <https://example.com/#deploys|x> @bo'), { '<@U9> <https://example.com/#deploys|x> <@U2>', {} })
    expect('a line start', conv('@bo\n#deploys'), { '<@U2>\n<#C1>', {} })
    expect('a name in other case', conv('@ADA.L #Deploys'), { '<@U1> <#C1>', {} })
    expect('to_text', mentions.to_text('<@U1> see <#C1|deploys> and <#C9|old>, <!here> <@U9>', people, channels),
      '@ada.l see #deploys and #old, @here <@U9>')
    local sent = 'hi <@U1> in <#C2> <!channel>'
    expect('to_text and back', (mentions.to_slack(mentions.to_text(sent, people, channels), people, channels)), sent)
  end
end
count('mentions', 1)

-- write completion: what the write buffers offer (user/slack/complete: @ people, # channels, : emoji; user/himalaya/
-- complete: the addresses of the To:, Cc: and Bcc: lines): where a sign or a header counts, what each offers, and
-- the address book's order (most mail first, never the account's own address or an automated sender). Made-up data.
do
  local sok, slack = pcall(require, 'user.slack.complete')
  local mok, mail = pcall(require, 'user.himalaya.complete')
  if not sok or not mok then
    problem('completion', 'user/slack/complete.lua or user/himalaya/complete.lua: ' .. tostring(sok and mail or slack))
  else
    local function expect(what, got, want)
      if not vim.deep_equal(got, want) then problem('completion', what .. ' gave ' .. vim.inspect(got) .. ', not ' .. vim.inspect(want)) end
    end
    local function where(before)
      local sign, query, col = slack.match(before)
      return sign and { sign, query, col } or false
    end
    expect('match an @', where('hi @ad'), { '@', 'ad', 3 })
    expect('match a bare @', where('@'), { '@', '', 0 })
    expect('match a # after a bracket', where('see (#dep'), { '#', 'dep', 5 })
    expect('match an emoji', where('ok :smi'), { ':', 'smi', 3 })
    expect('no match in an address', where('mail ada@exa'), false)
    expect('no match in a time', where('at 12:30'), false)
    expect('no match for a bare :', where('Note:'), false)
    expect('no match in a link', where('https://example.com/a#b'), false)
    local data = { people = { { id = 'U1', name = 'ada.l', real_name = 'Ada Lindqvist' } }, channels = { { id = 'C1', name = 'deploys' } },
      emoji = { smile = '😄', smiley = '😃', ['skin-tone-2'] = 'x', wave = '👋' }, own = { 'party-parrot' } }
    local function texts(sign, query)
      local out = vim.tbl_map(function(i) return i.text end, slack.items(data, sign, query))
      table.sort(out)
      return out
    end
    expect('people', texts('@', ''), { '@ada.l', '@channel', '@everyone', '@here' })
    expect('a person shows initials, name and handle', slack.items(data, '@', '')[1].label, 'AL  Ada Lindqvist  @ada.l')
    expect('channels', texts('#', ''), { '#deploys' })
    expect('emoji', texts(':', 'smi'), { ':smile:', ':smiley:' })
    expect('own emoji', texts(':', 'parrot'), { ':party-parrot:' })
    -- mail: only the header lines before the body
    local lines = { 'To: Ada L. <ada@example.com>, bo', 'Cc: ', 'Subject: x', 'Attach: ', '', 'To: not a header' }
    local function header(row, col)
      local query, start = mail.match(lines, row, col)
      return query and { query, start } or false
    end
    expect('To after a comma', header(1, #lines[1]), { 'bo', 30 })
    expect('an empty Cc', header(2, 4), { '', 4 })
    expect('not Subject', header(3, 10), false)
    expect('not in the body', header(6, 8), false)
    expect('a comma in quotes', (mail.match({ 'To: "Lindqvist, Ada" <ada@example.com>, "Lin' }, 1, 48)), '"Lin')
    local function env(from, to) return { from = from and { from } or nil, to = to and { to } or nil } end
    local book = mail.book({
      { env({ name = 'Ada Lindqvist', email = 'Ada@example.com' }), env({ name = 'Me', email = 'me@example.com' }, { email = 'ada@example.com' }),
        env({ name = 'Billing', email = 'no-reply@example.com' }), env({ email = 'bo@example.com' }) },
      { env({ name = 'Bo N.', email = 'BO@example.com' }, { name = 'Me', email = 'me@example.com' }) },
    }, 'me@example.com')
    expect('book order and merge', vim.tbl_map(function(a) return a.email:lower() .. ' ' .. a.count end, book),
      { 'ada@example.com 2', 'bo@example.com 2' })
    expect('book names', vim.tbl_map(function(a) return a.name or '-' end, book), { 'Ada Lindqvist', 'Bo N.' })
    expect('items by query', vim.tbl_map(function(i) return i.text end, mail.items(book, 'lind')), { 'Ada Lindqvist <ada@example.com>' })
    expect('items of a quote', #mail.items(book, '"Bo'), 1)
  end
end
count('completion', 1)

-- later: user/slack/later.lua, the times Send later offers and reads: the short list (today 17:00 only while it is
-- ahead, tomorrow 09:00, next Monday 09:00 at least two days away), what is typed (a clock, a day and a clock, a
-- weekday, am/pm, a date; a time that passed or isn't one gives nil and a reason) and how a time is described.
-- A fixed local Friday 10:00, so no clock or time zone of this machine matters.
do
  local ok, later = pcall(require, 'user.slack.later')
  if not ok then
    problem('later', 'user/slack/later.lua: ' .. tostring(later))
  else
    local function expect(what, got, want)
      if not vim.deep_equal(got, want) then problem('later', what .. ' gave ' .. vim.inspect(got) .. ', not ' .. vim.inspect(want)) end
    end
    local function t(y, mo, d, h, mi) return os.time({ year = y, month = mo, day = d, hour = h, min = mi or 0, sec = 0 }) end
    local friday = t(2026, 12, 4, 10)
    expect('the fixture is a Friday', os.date('%a', friday), 'Fri')
    local function labels(now) return vim.tbl_map(function(o) return o.label .. ' ' .. os.date('%d %H:%M', o.at) end, later.options(now)) end
    expect('options on a Friday morning', labels(friday), { 'today 17:00 04 17:00', 'tomorrow 09:00 05 09:00', 'next Monday 09:00 07 09:00' })
    expect('options after 17:00', labels(t(2026, 12, 4, 17, 30)), { 'tomorrow 09:00 05 09:00', 'next Monday 09:00 07 09:00' })
    expect('options on a Sunday', labels(t(2026, 12, 6, 10)), { 'today 17:00 06 17:00', 'tomorrow 09:00 07 09:00', 'next Monday 09:00 14 09:00' })
    expect('options on a Monday', labels(t(2026, 12, 7, 20)), { 'tomorrow 09:00 08 09:00', 'next Monday 09:00 14 09:00' })
    local function parsed(text) local at, why = later.parse(text, friday) return at and os.date('%d %H:%M', at) or ('nil: ' .. tostring(why)) end
    expect('a clock ahead is today', parsed('14:30'), '04 14:30')
    expect('a clock gone is tomorrow', parsed('9:15'), '05 09:15')
    expect('an hour', parsed('tomorrow 8'), '05 08:00')
    expect('an hour and minutes', parsed('tomorrow 8:30'), '05 08:30')
    expect('tmr', parsed('tmr 7'), '05 07:00')
    expect('today', parsed('today 16'), '04 16:00')
    expect('today gone', parsed('today 9'), 'nil: that time has passed')
    expect('a weekday ahead', parsed('mon 9'), '07 09:00')
    expect('the same weekday, gone, is next week', parsed('fri 9'), '11 09:00')
    expect('the same weekday, ahead', parsed('Friday 17:00'), '04 17:00')
    expect('next weekday', parsed('next fri 9'), '11 09:00')
    expect('a long name', parsed('Wednesday 9am'), '09 09:00')
    expect('pm', parsed('9pm'), '04 21:00')
    expect('pm apart', parsed('tomorrow 9 pm'), '05 21:00')
    expect('noon and midnight', { parsed('12pm'), parsed('12am') }, { '04 12:00', '05 00:00' })
    expect('a day alone', parsed('tomorrow'), '05 09:00')
    expect('a date', parsed('2026-12-24 08:00'), '24 08:00')
    expect('not a time', parsed('soon'), 'nil: not a day: soon')
    expect('a clock out of range', parsed('25:00'), 'nil: not a time: 25:00')
    expect('describe today', later.describe(t(2026, 12, 4, 17), friday), 'today 17:00')
    expect('describe tomorrow', later.describe(t(2026, 12, 5, 9), friday), 'tomorrow 09:00')
    expect('describe later', later.describe(t(2026, 12, 7, 9), friday), 'Mon 7 Dec 09:00')
    expect('describe next year', later.describe(t(2027, 1, 4, 9), friday), 'Mon 4 Jan 2027 09:00')
    -- what is due and how late a message went
    local queue = { { id = 'a', at = friday + 600 }, { id = 'b', at = friday - 60 }, { id = 'c', at = friday }, { id = 'd', at = friday + 7200 } }
    expect('due, soonest first', vim.tbl_map(function(m) return m.id end, later.due(queue, friday)), { 'b', 'c' })
    expect('nothing due', #later.due(queue, friday - 3600), 0)
    expect('soon', vim.tbl_map(function(m) return m.id end, later.soon(queue, friday, 3600)), { 'a', 'b', 'c' })
    expect('late wording', vim.tbl_map(function(s) return later.late(friday, friday + s) end, { 0, 119, 120, 900, 7200, 7300, 86400, 3 * 86400 }),
      { '', '', '2 min late', '15 min late', '2 h late', '2 h late', '1 day late', '3 days late' })
    -- the queue on disk, in a throwaway state directory: add, list, update, claim once, release, finish, remove, mode
    local state = vim.fn.tempname()
    vim.uv.os_setenv('XDG_STATE_HOME', state)
    local id = later.add({ ws = 'w', channel = 'C1', text = 'hello <@U1>', at = friday + 60, where = 'to #general' })
    later.add({ ws = 'w', channel = 'C2', thread_ts = '1.2', text = 'earlier', at = friday + 30 })
    expect('list, soonest first', vim.tbl_map(function(m) return m.text end, later.list()), { 'earlier', 'hello <@U1>' })
    expect('a message keeps its fields', { later.list()[2].where, later.list()[1].thread_ts, later.list()[2].ws }, { 'to #general', '1.2', 'w' })
    local dirpath = state .. '/nvim/messages/slack-later'
    local mode = vim.uv.fs_stat(dirpath .. '/' .. id .. '.json').mode % 512
    expect('file mode 600', mode, tonumber('600', 8))
    expect('dir mode 700', vim.uv.fs_stat(dirpath).mode % 512, tonumber('700', 8))
    expect('update', later.update(id, 'changed') and later.list()[2].text, 'changed')
    local got = later.claim(id)
    expect('claim gives the message', got and got.text, 'changed')
    expect('a second claim gets nothing', later.claim(id), nil)
    expect('a claimed message is off the list', #later.list(), 1)
    expect('release puts it back', later.release(id) and #later.list(), 2)
    later.claim(id)
    later.finish(id)
    expect('finish removes it', #later.list(), 1)
    later.add({ id = id, ws = 'w', channel = 'C1', text = 'back', at = friday + 60 })
    expect('add with its id puts a cancelled message back', later.list()[2].id, id)
    later.remove(id)
    expect('remove', #later.list(), 1)
    vim.fn.writefile({ 'not json' }, dirpath .. '/junk.json')
    expect('a broken file is skipped', #later.list(), 1)
    -- a message queued an hour ago and claimed now is a fresh claim: list() must not put it back (it would be sent twice)
    local old_id = later.add({ ws = 'w', channel = 'C3', text = 'queued long ago', at = friday + 90 })
    local hour_ago = os.time() - 3600
    vim.uv.fs_utime(dirpath .. '/' .. old_id .. '.json', hour_ago, hour_ago)
    expect('claim of an old file', later.claim(old_id) and true, true)
    expect('a fresh claim has a new mtime', os.time() - vim.uv.fs_stat(dirpath .. '/' .. old_id .. '.sending').mtime.sec < 5, true)
    later.list()
    expect('list keeps a fresh claim', { vim.uv.fs_stat(dirpath .. '/' .. old_id .. '.sending') ~= nil, (vim.uv.fs_stat(dirpath .. '/' .. old_id .. '.json')) }, { true, nil })
    expect('update of a claimed message', { later.update(old_id, 'x') }, { false, 'sending' })
    expect('a claimed message got no second copy', (vim.uv.fs_stat(dirpath .. '/' .. old_id .. '.json')), nil)
    expect('remove of a claimed message', { later.remove(old_id) }, { false, 'sending' })
    expect('remove of an unknown message', { later.remove('nope') }, { false, 'gone' })
    local stale = os.time() - 700
    vim.uv.fs_utime(dirpath .. '/' .. old_id .. '.sending', stale, stale)
    later.list()
    expect('list recovers a claim over 10 minutes old', vim.uv.fs_stat(dirpath .. '/' .. old_id .. '.json') ~= nil, true)
    later.remove(old_id)
    -- the picker: the highlighted entry wins over the typed text; typed text is parsed only when nothing matched
    local mon = t(2026, 12, 7, 9)
    expect('pick: highlighted entry wins over `mon`', { later.pick('mon', mon, friday) }, { mon })
    expect('pick: typed time without an entry', os.date('%d %H:%M', (later.pick('fri 9', nil, friday))), '11 09:00')
    expect('pick: nothing', { later.pick('', nil, friday) }, { nil, 'Pick a time' })
  end
end
count('later', 1)

-- gmail: the archive of a Gmail store finds each mail by its Message-ID through Gmail's API
-- (user/himalaya/gmail.lua); the search must be URL-encoded whole, without the <> a Message-ID header has, so a
-- `+` or `/` in it doesn't change the search. Made-up ids, no request.
do
  local ok, gmail = pcall(require, 'user.himalaya.gmail')
  if not ok then
    problem('gmail', 'user/himalaya/gmail.lua: ' .. tostring(gmail))
  else
    for _, c in ipairs({
      { '<a+b/c@mail.example.com>', 'rfc822msgid%3Aa%2Bb%2Fc%40mail.example.com' },
      { 'plain.id-1_x~y@example.com', 'rfc822msgid%3Aplain.id-1_x~y%40example.com' },
    }) do
      local got = gmail.query(c[1])
      if got ~= c[2] then problem('gmail', 'query(' .. c[1] .. ') gave ' .. tostring(got) .. ', not ' .. c[2]) end
    end
    -- mids: a mail without a Message-ID refuses the whole list (no holes that made the count never reach 0)
    local got, missing = gmail.mids({ { messageId = '<a@x>' }, {}, { messageId = '' } })
    if got ~= nil or missing ~= 2 then problem('gmail', 'mids of envelopes without a Message-ID gave ' .. vim.inspect({ got, missing })) end
    if not vim.deep_equal(gmail.mids({ { messageId = '<a@x>' }, { messageId = '<b@x>' } }), { '<a@x>', '<b@x>' }) then
      problem('gmail', 'mids of whole envelopes lost one')
    end
    -- labels against stand-in ortie and curl (first on PATH, never Google): exactly one of done/fail, whatever the
    -- lookups answer, also two Gmail ids for one Message-ID and a lookup that finds nothing
    local bin = vim.fn.tempname()
    vim.fn.mkdir(bin, 'p')
    local function tool(name, body)
      vim.fn.writefile({ '#!/bin/sh', body }, bin .. '/' .. name)
      vim.uv.fs_chmod(bin .. '/' .. name, tonumber('755', 8))
    end
    tool('ortie', 'echo tok')
    -- curl: a lookup answers by its q=; batchModify answers {}; the stand-in's input is the argument list
    tool('curl', [[case "$*" in
  *batchModify*) echo '{}' ;;
  *q=*two*) echo '{"messages":[{"id":"g1"},{"id":"g2"}]}' ;;
  *q=*none*) echo '{}' ;;
  *) echo '{"messages":[{"id":"g3"}]}' ;;
esac]])
    local path = vim.env.PATH
    vim.env.PATH = bin .. ':' .. path
    if vim.fn.exepath('curl') ~= bin .. '/curl' or vim.fn.exepath('ortie') ~= bin .. '/ortie' then
      problem('gmail', 'the stand-in curl or ortie is not first on PATH')
    else
      local function run(mids)
        local calls = { done = 0, fail = 0, n = nil }
        local notify = vim.notify
        vim.notify = function() end
        gmail.labels('acc', mids, { remove = { 'INBOX' } }, function(n) calls.done, calls.n = calls.done + 1, n end,
          function() calls.fail = calls.fail + 1 end)
        vim.wait(5000, function() return calls.done + calls.fail > 0 end, 20)
        vim.wait(100)
        vim.notify = notify
        return calls
      end
      local c = run({ '<one@x>', '<two@x>' })
      if not (c.done == 1 and c.fail == 0 and c.n == 3) then problem('gmail', 'labels with two ids for one mail gave ' .. vim.inspect(c)) end
      c = run({ '<one@x>', '<none@x>' })
      if not (c.done == 0 and c.fail == 1) then problem('gmail', 'labels with a mail not found gave ' .. vim.inspect(c)) end
    end
    vim.env.PATH = path
  end
end
count('gmail', 1)

-- waiting: user/messages/waiting.lua, who is waiting on you (docs/himalaya.md, "Waiting on others"): the ages,
-- whether a text asks (a ? of your own, not in a quote, a link or a signature), which of your Slack messages may
-- wait (a DM, a group DM or a thread reply, between 2 hours and 7 days, the newest per DM or thread), whether a
-- DM or thread answered (a person after you, not a bot), which sent mails wait (no later mail in the
-- conversation by Message-ID or by subject and person, to a person, a day to 14 days old), the sidebar entry and
-- e's state file (in a throwaway state directory). Made-up messages, no himalaya or Slack.
do
  local state = vim.fn.tempname()
  vim.uv.os_setenv('XDG_STATE_HOME', state)
  local ok, waiting = pcall(require, 'user.messages.waiting')
  local sok, senders = pcall(require, 'user.himalaya.senders')
  local fok, filters = pcall(require, 'user.himalaya.filters')
  if not (ok and sok and fok) then
    problem('waiting', 'user/messages/waiting.lua: ' .. tostring(not ok and waiting or not sok and senders or filters))
  else
    local function expect(what, got, want)
      if not vim.deep_equal(got, want) then problem('waiting', what .. ' gave ' .. vim.inspect(got) .. ', not ' .. vim.inspect(want)) end
    end
    expect('ages', { waiting.age(30), waiting.age(45 * 60), waiting.age(3 * 3600 + 5), waiting.age(6 * 86400 + 7),
      waiting.age(2 * 86400 - 0.0001) }, { '1m', '45m', '3h', '6d', '2d' })
    expect('old', { waiting.old(3 * 86400), waiting.old(3 * 86400 + 1) }, { false, true })
    expect('asks', vim.tbl_map(waiting.asks, {
      'Could you send the figures by Friday?',
      'Thanks, see you then.',
      'See https://example.com/report?id=4 for it.',
      'Done.\n\nOn Thu, 4 Dec 2026 at 18:02, Ada Lindqvist <ada@example.com> wrote:\n> Can you check this?',
      '> Is it ready?\nYes it is.',
      'Here it is.\n-- \nAny questions? Call me.',
      'Is <@U0123|ada> around? &gt; not a quote',
      'ok\n-----Original Message-----\nFrom: Bo\nAre you in?',
    }), { true, false, false, false, false, false, true, false })

    -- Slack: your own messages of a search, now a fixed time
    local now = 1800000000
    local function match(id, ts_ago, text, extra)
      local m = vim.tbl_extend('force', { ts = string.format('%d.000100', now - ts_ago), user = 'UME', text = text,
        channel = { id = id, is_im = id:match('^D') ~= nil } }, extra or {})
      return m
    end
    local thread = string.format('%d.000100', now - 6 * 86400)
    local found = waiting.slack({
      match('D01', 2 * 86400, 'Can you review it?'),
      match('D01', 86400, 'Still keen?'),
      match('D01', 3600, 'No rush, by the way.'),
      match('C01', 5 * 86400, 'Who owns this?', { channel = { id = 'C01', name = 'team-ops' },
        permalink = 'https://acme.example.com/archives/C01/p1?thread_ts=' .. thread .. '&cid=C01' }),
      match('C02', 86400, 'Anyone around?', { channel = { id = 'C02', name = 'general' } }),
      match('D02', 30 * 60, 'Lunch?'),
      match('D03', 8 * 86400, 'Still there?'),
      match('G01', 86400 + 60, 'Thoughts?', { channel = { id = 'G01', is_mpim = true, name = 'mpdm-ada--bo-1' } }),
    }, 'UME', now)
    expect('slack: which wait', vim.tbl_map(function(c) return c.channel .. (c.reply and ' thread' or '') .. ' ' .. c.text end, found),
      { 'D01 Still keen?', 'G01 Thoughts?', 'C01 thread Who owns this?' })
    local dm, reply = found[1], found[3]
    local after = string.format('%d.000100', now - 3600)
    expect('slack: answered in the DM', waiting.slack_answered(dm, { { ts = dm.ts, user = 'UME' }, { ts = after, user = 'UBO' } }, 'UME'), true)
    expect('slack: a bot is no answer', waiting.slack_answered(dm, { { ts = after, user = 'UBOT', bot_id = 'B1' } }, 'UME'), false)
    expect('slack: you again is no answer', waiting.slack_answered(dm, { { ts = after, user = 'UME' } }, 'UME'), false)
    expect('slack: replies under it', waiting.slack_answered(dm, { { ts = dm.ts, user = 'UME', reply_count = 1, reply_users = { 'UBO' } } }, 'UME'), true)
    expect('slack: before it is no answer', waiting.slack_answered(reply, { { ts = thread, user = 'UBO' }, { ts = reply.ts, user = 'UME' } }, 'UME'), false)

    -- mail: sent and inbox envelopes, dates as himalaya gives them
    local function iso(ago) return os.date('!%Y-%m-%dT%H:%M:%S+00:00', now - ago) end
    local function env(id, ago, from, to, subject, extra)
      return vim.tbl_extend('force', { id = id, messageId = '<' .. id .. '@example.com>', date = iso(ago),
        from = { { email = from } }, to = { { email = to } }, subject = subject }, extra or {})
    end
    local me = 'me@example.com'
    local sent = {
      env('s1', 2 * 86400, me, 'ada@example.com', 'Re: Budget', { inReplyTo = '<a0@example.com>' }),
      env('s2', 3 * 86400, me, 'bo@example.com', 'Lunch?'),
      env('s3', 5 * 86400, me, 'cy@example.com', 'Contract draft'),
      env('s4', 2 * 86400, me, 'no-reply@service.example.com', 'Your ticket'),
      env('s5', 6 * 3600, me, 'dee@example.com', 'Today'),
      env('s6', 20 * 86400, me, 'fay@example.com', 'Old one'),
      env('s7', 4 * 86400, me, 'hal@example.com', 'Offsite'),
      env('s8', 86400 + 60, me, 'hal@example.com', 'Re: Offsite'),
    }
    local inbox = {
      env('a0', 3 * 86400, 'ada@example.com', me, 'Budget'),
      env('b1', 2 * 86400, 'bo@example.com', me, 'Re: Lunch?', { inReplyTo = '<s2@example.com>' }),
      env('c1', 4 * 86400, 'cy@example.com', me, 'Re: Contract draft'),
      env('x1', 86400, 'zed@example.com', me, 'Re: Budget'),
    }
    local opts = { me = me, now = now, stamp = filters.stamp, subject_key = senders.subject_key, automated = senders.automated }
    expect('mail: which wait', vim.tbl_map(function(e) return e.id end, waiting.mail(sent, inbox, opts)), { 's8', 's1' })
    expect('mail: without the inbox', vim.tbl_map(function(e) return e.id end, waiting.mail(sent, {}, opts)), { 's8', 's1', 's2', 's3' })
    expect('mail: recipients', waiting.recipients(sent, opts),
      { 'ada@example.com', 'bo@example.com', 'cy@example.com', 'dee@example.com', 'fay@example.com', 'hal@example.com' })

    local head, c = waiting.head('6d', '✉', 'Ada L.')
    expect('head', { head:sub(c.age_from + 1, c.age_to), head:sub(c.whom_from + 1, c.whom_to) }, { '6d', 'Ada L.          ' })
    local e = waiting.entry({ 3600, 4 * 86400, 5 * 86400 }, 'w', function() end, false)
    expect('entry', { e.text, e.badge, e.hot, e.unread }, { 'Waiting', '3', '2', true })
    expect('entry of none', { waiting.entry({}, 'w').badge, waiting.entry({}, 'w').hot }, {})

    waiting.dismiss('slack-acme-D01-1.2', 'about')
    expect('dismissed', { waiting.dismissed('slack-acme-D01-1.2'), waiting.dismissed('slack-acme-D01-9') }, { true, false })
    local st = vim.uv.fs_stat(state .. '/inbox-tasks/waiting')
    if not st or bit.band(st.mode, tonumber('777', 8)) ~= tonumber('700', 8) then problem('waiting', 'the state directory is not mode 700') end
    waiting.restore('slack-acme-D01-1.2')
    expect('restored', waiting.dismissed('slack-acme-D01-1.2'), false)
  end
end
count('waiting', 1)

-- alerts: user/messages/alerts.lua tells what came in once (docs/slack.md, "Alerts"): which candidates are new
-- (not alerted before, newer than the source's last offer, at most an hour back), the tmux badge from the
-- pending ones, a notification's title, several in one, and offer and settle against a throwaway state
-- directory, outside tmux and with every item on screen, so nothing is shown and no tmux option is set.
do
  vim.uv.os_unsetenv('TMUX')
  local state = vim.fn.tempname()
  vim.uv.os_setenv('XDG_STATE_HOME', state)
  local ok, alerts = pcall(require, 'user.messages.alerts')
  if not ok then
    problem('alerts', 'user/messages/alerts.lua: ' .. tostring(alerts))
  else
    local function expect(what, got, want)
      if not vim.deep_equal(got, want) then problem('alerts', what .. ' gave ' .. vim.inspect(got) .. ', not ' .. vim.inspect(want)) end
    end
    local now = 1800000000
    local function item(id, ago, kind, who, where)
      return { id = id, at = now - ago, kind = kind, who = who, where = where, text = 'Can we talk?' }
    end
    local st = { since = { ['slack:acme'] = now - 600 }, items = { old = { kind = 'dm', pending = true } } }
    local new = alerts.fresh(st, 'slack:acme', { item('old', 60, 'dm', 'Ada L.'), item('a', 120, 'dm', 'Ada L.'),
      item('b', 30, 'mention', 'Jonas K.', '#team-ops'), item('c', 1200, 'dm', 'Bo N.') }, now)
    expect('fresh: new since the last offer, newest first', vim.tbl_map(function(i) return i.id end, new), { 'b', 'a' })
    expect('fresh: the first offer looks 15 minutes back, not hours',
      vim.tbl_map(function(i) return i.id end, alerts.fresh({ since = {}, items = {} }, 'mail:gmail',
        { item('m1', 600, 'mail', 'Ada L.'), item('m2', 3 * 3600, 'mail', 'Bo N.') }, now)), { 'm1' })
    expect('badge', alerts.badge({ items = { x = { kind = 'dm', pending = true }, y = { kind = 'mention', pending = true },
      z = { kind = 'mail', pending = true }, w = { kind = 'mail', pending = false } } }), '@2 ✉1')
    expect('badge of none', alerts.badge({ items = {} }), '')
    expect('titles', { alerts.title(item('a', 0, 'mention', 'Jonas K.', '#team-ops')), alerts.title(item('b', 0, 'mail', 'Ada L.')),
      alerts.title(item('c', 0, 'dm', 'Bo N.')) }, { 'Jonas K. in #team-ops', 'Ada L. · mail', 'Bo N. · DM' })
    local s = alerts.summary({ item('a', 0, 'mention', 'Jonas K.', '#team-ops'), item('b', 9, 'dm', 'Ada L.'), item('c', 9, 'dm', 'Ada L.') })
    expect('several in one', { s.title, s.text }, { '3 new: Jonas K., Ada L.', 'Jonas K. in #team-ops: Can we talk?' })
    if not vim.fn.stdpath('state'):find(state, 1, true) then
      problem('alerts', "stdpath('state') doesn't follow XDG_STATE_HOME: offer and settle not tried")
    else
      local t = os.time()
      local function live(id, kind) return { id = id, at = t - 30, kind = kind, who = 'Ada L.', text = 'Hi', open = { id = id } } end
      local shown = function() return true end
      alerts.offer('mail:gmail', { live('m1', 'mail'), live('m2', 'mail') }, shown)
      alerts.offer('mail:gmail', { live('m1', 'mail') }, shown)
      local function kept()
        local f = io.open(state .. '/nvim/messages/alerts.json')
        local data = f and vim.json.decode(f:read('*a')) or {}
        if f then f:close() end
        return data
      end
      expect('offer keeps each once', alerts.badge(kept()), '✉2')
      alerts.settle('mail:gmail', function(it) if it.open.id == 'm1' then return false end end)
      expect('settle drops the read one', alerts.badge(kept()), '✉1')
      alerts.settle('slack:acme', function() return false end)
      expect('settle of another source', alerts.badge(kept()), '✉1')
    end
  end
end
count('alerts', 1)
