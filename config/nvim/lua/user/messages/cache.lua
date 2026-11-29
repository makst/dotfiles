-- The messages cache of mail and Slack: what a list or thread last showed, kept on disk so the first open after
-- starting nvim shows it at once while the tool asks again (docs/slack.md, "Config"). Used by user/slack/chat
-- (lists, threads, names, the conversations ;# lists, the prefetch's lock) and meant for user/himalaya/mail;
-- :Messages clear-cache [tool] (user/messages/config) empties it. These are work messages in plain files, so the
-- directories are mode 700 and the files 600, and nothing leaves the cache directory.
--
--   cache.get(tool, account, key)         the value and when it was saved (os.time()), or nil when there is none
--                                         (or the file was corrupt: it is removed)
--   cache.put(tool, account, key, value)  saves value (anything vim.json encodes) under key; the file is written
--                                         off the main loop, to a temporary file renamed into place, so a reader
--                                         never sees half of it; one write per file at a time, the newest value
--                                         waits for the next, so writes to one key land in order
--   cache.remove(tool, account, key)      forgets one key
--   cache.clear([tool])                   removes everything of the tool (everything without one), then calls
--                                         what on_clear(tool, fn) registered for it, so a tool drops what it
--                                         holds in memory, which would be written straight back
--   cache.lock(tool, name[, max_age])     true when this nvim now holds the lock <name> of the tool: a file made
--                                         with O_EXCL holding the pid and the time; one held by a dead process, or
--                                         older than max_age seconds (15 minutes), is taken over; false when
--                                         another nvim holds it. cache.unlock(tool, name) lets it go.
-- tool and account name the directory, key the file (any string); each is made safe as a file name. Writes
-- <stdpath('cache')>/messages/<tool>/<account>/<key>.json and <tool>/<name>.lock, nothing else. Leftover
-- *.tmp files of a killed nvim are removed when a directory is first used.
--
-- Exception to "nothing deletes for good" (docs/design.md, "Safe to try"): clear(), remove() and the removal of
-- a corrupt file delete with unlink, not to the Trash. It is a cache of private work messages that the tool
-- can fetch again, and moving them to the Trash would leave them where the cache's 700 mode no longer covers
-- them (docs/slack.md, "To look out for").
local M = {}

local uv = vim.uv

local function root() return vim.fn.stdpath('cache') .. '/messages' end

-- safe(s): s as one path component: letters, digits and - _ . kept, the rest _; a leading dot too
local function safe(s)
  s = tostring(s):gsub('[^%w%-_.]', '_'):gsub('^%.', '_')
  return s == '' and '_' or s
end

-- file_name(key): the file for a key: its readable start and a hash of the whole key, so two keys differing
-- only in what safe() drops don't share a file, and a long key stays short
local function file_name(key)
  return safe(key):sub(1, 60) .. '-' .. vim.fn.sha256(tostring(key)):sub(1, 12) .. '.json'
end

local MODE_DIR, MODE_FILE = tonumber('700', 8), tonumber('600', 8)

-- private[path] is true once this nvim has made the directory 700, so it isn't checked on every put
local private = {}

-- sweep(path): *.tmp files older than a minute (a killed nvim left them) removed
local function sweep(path)
  local handle = uv.fs_scandir(path)
  while handle do
    local name, kind = uv.fs_scandir_next(handle)
    if not name then break end
    if kind == 'file' and name:match('%.tmp$') then
      local stat = uv.fs_stat(path .. '/' .. name)
      if stat and os.time() - stat.mtime.sec > 60 then uv.fs_unlink(path .. '/' .. name) end
    end
  end
end

-- ensure(path, base): the directory and the ones above it inside base (the cache's root), each mode 700 (one
-- that exists with another mode is fixed); those above base are nvim's own and get the usual mode. Uses uv
-- alone, so it can run in a file callback.
local function ensure(path, base)
  if private[path] then return end
  local inside = path == base or vim.startswith(path, base .. '/')
  local parent = vim.fs.dirname(path)
  if parent ~= path and not uv.fs_stat(parent) or (inside and path ~= base) then ensure(parent, base) end
  if not uv.fs_stat(path) then uv.fs_mkdir(path, inside and MODE_DIR or tonumber('755', 8)) end
  if inside then
    local stat = uv.fs_stat(path)
    if stat and bit.band(stat.mode, tonumber('777', 8)) ~= MODE_DIR then uv.fs_chmod(path, MODE_DIR) end
    sweep(path)
  end
  private[path] = true
end

local function dir(tool, account) return root() .. '/' .. safe(tool) .. '/' .. safe(account) end

function M.get(tool, account, key)
  local path = dir(tool, account) .. '/' .. file_name(key)
  local fd = uv.fs_open(path, 'r', MODE_FILE)
  if not fd then return nil end
  local stat = uv.fs_fstat(fd)
  local text = stat and uv.fs_read(fd, stat.size, 0)
  uv.fs_close(fd)
  local ok, data = pcall(vim.json.decode, text or '', { luanil = { object = true, array = true } })
  if not ok or type(data) ~= 'table' or data.key ~= key or data.value == nil then
    uv.fs_unlink(path)
    return nil
  end
  return data.value, data.at
end

local counter = 0

-- writing[path] is true while a write to the file is going; waiting[path] = { text, folder, base } the newest
-- value asked for meanwhile
local writing, waiting = {}, {}

-- write(path, text, folder, base): text to path through a temporary file; when the directory is gone (the cache
-- was deleted while nvim runs) it is made again once. Then the value waiting for the file, if any, is written.
local function write(path, text, folder, base, retried)
  writing[path] = true
  counter = counter + 1
  local tmp = ('%s.%d.%d.tmp'):format(path, uv.os_getpid(), counter)
  local function finish()
    writing[path] = nil
    local next = waiting[path]
    waiting[path] = nil
    if next then write(path, next[1], next[2], next[3]) end
  end
  uv.fs_open(tmp, 'w', MODE_FILE, function(err, fd)
    if err or not fd then
      if not retried then
        private = {}
        ensure(folder, base)
        return write(path, text, folder, base, true)
      end
      return finish()
    end
    uv.fs_write(fd, text, 0, function(werr)
      uv.fs_close(fd, function()
        if werr then
          uv.fs_unlink(tmp)
          return finish()
        end
        uv.fs_rename(tmp, path, function(rerr)
          if rerr then uv.fs_unlink(tmp) end
          finish()
        end)
      end)
    end)
  end)
end

function M.put(tool, account, key, value)
  local folder, base = dir(tool, account), root()
  ensure(folder, base)
  local ok, text = pcall(vim.json.encode, { key = key, at = os.time(), value = value })
  if not ok then return end
  local path = folder .. '/' .. file_name(key)
  if writing[path] then
    waiting[path] = { text, folder, base }
  else
    write(path, text, folder, base)
  end
end

function M.remove(tool, account, key)
  local path = dir(tool, account) .. '/' .. file_name(key)
  waiting[path] = nil
  uv.fs_unlink(path)
end

-- remove_tree(path): the files below path (a directory) and the directories, depth first
local function remove_tree(path)
  local handle = uv.fs_scandir(path)
  while handle do
    local name, kind = uv.fs_scandir_next(handle)
    if not name then break end
    if kind == 'directory' then remove_tree(path .. '/' .. name) else uv.fs_unlink(path .. '/' .. name) end
  end
  uv.fs_rmdir(path)
end

-- hooks[tool] = the functions on_clear gave; hooks[''] are for any tool
local hooks = {}

function M.on_clear(tool, fn)
  hooks[tool] = hooks[tool] or {}
  table.insert(hooks[tool], fn)
end

function M.clear(tool)
  waiting = {}
  if tool then remove_tree(root() .. '/' .. safe(tool)) else remove_tree(root()) end
  private = {}
  for name, fns in pairs(hooks) do
    if not tool or name == tool then
      for _, fn in ipairs(fns) do fn() end
    end
  end
end

-- tools(): the tools that have something cached, for :Messages clear-cache's completion
function M.tools()
  local out, handle = {}, uv.fs_scandir(root())
  while handle do
    local name, kind = uv.fs_scandir_next(handle)
    if not name then break end
    if kind == 'directory' then table.insert(out, name) end
  end
  return out
end

-- alive(pid): whether a process with this pid exists (one we may not signal still does)
local function alive(pid)
  local ok, err = uv.kill(pid, 0)
  return ok == 0 or (err or ''):match('^EPERM') ~= nil
end

-- held[path] is true for the locks this nvim holds
local held = {}

function M.lock(tool, name, max_age)
  max_age = max_age or 900
  local base = root()
  local folder = base .. '/' .. safe(tool)
  ensure(folder, base)
  local path = folder .. '/' .. safe(name) .. '.lock'
  local function take()
    local fd = uv.fs_open(path, 'wx', MODE_FILE)
    if not fd then return false end
    uv.fs_write(fd, ('%d %d'):format(uv.os_getpid(), os.time()), 0)
    uv.fs_close(fd)
    held[path] = true
    return true
  end
  if take() then return true end
  local fd = uv.fs_open(path, 'r', MODE_FILE)
  local text = ''
  if fd then
    local stat = uv.fs_fstat(fd)
    text = stat and uv.fs_read(fd, stat.size, 0) or ''
    uv.fs_close(fd)
  end
  local pid, at = text:match('^(%d+) (%d+)%s*$')
  if pid and alive(tonumber(pid)) and os.time() - tonumber(at) <= max_age then return false end
  -- stale or unreadable: the one that renames it away first takes over
  local gone = ('%s.%d.stale'):format(path, uv.os_getpid())
  if uv.fs_rename(path, gone) then
    uv.fs_unlink(gone)
    return take()
  end
  return false
end

function M.unlock(tool, name)
  local path = root() .. '/' .. safe(tool) .. '/' .. safe(name) .. '.lock'
  if held[path] then
    held[path] = nil
    uv.fs_unlink(path)
  end
end

-- a lock this nvim still holds when it exits goes with it
vim.api.nvim_create_autocmd('VimLeavePre', { callback = function()
  for path in pairs(held) do uv.fs_unlink(path) end
end })

return M
