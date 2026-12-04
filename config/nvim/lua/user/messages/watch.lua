-- The nvim that keeps an eye on mail and Slack in the background (docs/slack.md, "Which nvims prefetch"): one
-- nvim at a time, of those that may prefetch Slack's views, asks for what no list on screen asks for: who is
-- waiting on you (user/messages/waiting), every 15 minutes, and what came in that needs you, every 5 minutes,
-- which it alerts (user/messages/alerts; after this nvim's other answers of unread Slack or inbox mail too). Used by user/slack/config (at start-up, where the
-- prefetch starts) and by user/slack/chat and user/himalaya/mail (a list opened), which call start().
--
--   watch.start()     this nvim may watch (it has a UI): it tries for the lock now and then each minute, and while
--                     it holds it, runs each job below when its time has come; once per nvim, later calls do
--                     nothing
--   watch.holding()   whether this nvim holds the lock now
--
-- The lock is the messages cache's `slack/watch.lock` (user/messages/cache, next to Slack's prefetch lock),
-- renewed each minute, so it is taken over 5 minutes after its nvim was killed (at once when it exited). The jobs
-- are below, each { name, every (seconds), run(done) }: run asks for what it keeps (in the messages cache) and
-- calls done() when it is over, failed or not; a job never runs twice at once. They run the first time a minute
-- after the lock is taken.
local M = {}

local cache = require('user.messages.cache')

local jobs = {
  { name = 'slack waiting', every = 900, run = function(done) require('user.slack.chat').waiting_refresh(done) end },
  { name = 'mail waiting', every = 900, run = function(done) require('user.himalaya.mail').waiting_refresh(done) end },
  { name = 'slack alerts', every = 300, run = function(done) require('user.slack.chat').alerts_scan(done) end },
  { name = 'mail alerts', every = 300, run = function(done) require('user.himalaya.mail').alerts_scan(done) end },
}

local started, held, timer = false, false, nil
local last, running = {}, {}

function M.holding() return held end

local function tick()
  held = cache.lock('slack', 'watch', 300)
  if not held then return end
  for _, job in ipairs(jobs) do
    if not running[job.name] and os.time() - (last[job.name] or 0) >= job.every then
      running[job.name], last[job.name] = true, os.time()
      local ok, err = pcall(job.run, function() running[job.name] = nil end)
      if not ok then
        running[job.name] = nil
        vim.notify('Messages, ' .. job.name .. ': ' .. tostring(err), vim.log.levels.ERROR)
      end
    end
  end
end

function M.start()
  if started or #vim.api.nvim_list_uis() == 0 then return end
  started = true
  held = cache.lock('slack', 'watch', 300)
  -- the jobs wait a minute, so start-up and the prefetch go first
  for _, job in ipairs(jobs) do last[job.name] = os.time() - job.every + 60 end
  timer = vim.uv.new_timer()
  timer:start(60000, 60000, vim.schedule_wrap(tick))
end

return M
