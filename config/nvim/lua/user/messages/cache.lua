-- The messages cache of mail and Slack: what a list or thread last showed, kept on disk so the first open after
-- starting nvim shows it at once while the tool asks again (docs/slack.md, "Config"). Used by user/slack/chat
-- (lists, threads, names, the conversations ;# lists) and meant for user/himalaya/mail; :Messages clear-cache
-- [tool] (user/messages/config) empties it. These are work messages in plain files, so the directories are
-- mode 700 and the files 600, and nothing leaves the cache directory.
--
--   cache.get(tool, account, key)         the value and when it was saved (os.time()), or nil when there is none
--                                         (or the file was corrupt: it is removed)
--   cache.put(tool, account, key, value)  saves value (anything vim.json encodes) under key; the file is written
--                                         off the main loop, to a temporary file renamed into place, so a reader
--                                         never sees half of it
--   cache.clear([tool])                   removes everything of the tool (everything without one)
-- tool and account name the directory, key the file (any string); each is made safe as a file name. Writes
-- <stdpath('cache')>/messages/<tool>/<account>/<key>.json, nothing else.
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

-- private[path] is true once this nvim has made the directory 700, so it isn't checked on every put
local private = {}

-- ensure(path): the directory and the ones above it inside the cache, each mode 700 (one that exists with
-- another mode is fixed)
local function ensure(path)
  if private[path] then return end
  local parent = vim.fs.dirname(path)
  if path ~= root() and parent ~= path and vim.startswith(path, root()) then ensure(parent) end
  if not uv.fs_stat(path) then
    vim.fn.mkdir(vim.fs.dirname(path), 'p') -- the cache directory above the root: nvim's own, its mode isn't ours
    uv.fs_mkdir(path, tonumber('700', 8))
  end
  local stat = uv.fs_stat(path)
  if stat and bit.band(stat.mode, tonumber('777', 8)) ~= tonumber('700', 8) then uv.fs_chmod(path, tonumber('700', 8)) end
  private[path] = true
end

local function dir(tool, account) return root() .. '/' .. safe(tool) .. '/' .. safe(account) end

function M.get(tool, account, key)
  local path = dir(tool, account) .. '/' .. file_name(key)
  local fd = uv.fs_open(path, 'r', tonumber('600', 8))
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

function M.put(tool, account, key, value)
  local folder = dir(tool, account)
  ensure(folder)
  local ok, text = pcall(vim.json.encode, { key = key, at = os.time(), value = value })
  if not ok then return end
  counter = counter + 1
  local path = folder .. '/' .. file_name(key)
  local tmp = ('%s.%d.%d.tmp'):format(path, uv.os_getpid(), counter)
  uv.fs_open(tmp, 'w', tonumber('600', 8), function(err, fd)
    if err or not fd then return end
    uv.fs_write(fd, text, 0, function(werr)
      uv.fs_close(fd, function()
        if werr then return uv.fs_unlink(tmp) end
        uv.fs_rename(tmp, path, function(rerr) if rerr then uv.fs_unlink(tmp) end end)
      end)
    end)
  end)
end

-- remove(path): the files below path (a directory) and the directories, depth first
local function remove(path)
  local handle = uv.fs_scandir(path)
  while handle do
    local name, kind = uv.fs_scandir_next(handle)
    if not name then break end
    if kind == 'directory' then remove(path .. '/' .. name) else uv.fs_unlink(path .. '/' .. name) end
  end
  uv.fs_rmdir(path)
  private[path] = nil
end

function M.clear(tool)
  if tool then remove(root() .. '/' .. safe(tool)) else remove(root()) end
  private = {}
end

-- tools(): the tools that have something cached, for :Messages clear-cache's completion
function M.tools()
  local out, handle = {}, uv.fs_scandir(root())
  while handle do
    local name = uv.fs_scandir_next(handle)
    if not name then break end
    table.insert(out, name)
  end
  return out
end

return M
