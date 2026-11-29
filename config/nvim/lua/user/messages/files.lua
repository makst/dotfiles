-- A message's files in yazi: mail's attachments and a Slack thread's files, downloaded by user/himalaya/mail and
-- user/slack/chat (gf) into a folder of the messages cache (user/messages/cache, cache.folder), then shown here.
-- yazi is the shell's file manager (docs/design.md, "One tool per job": files to open), so the files are browsed
-- with its keys: j/k go from one to the next with a preview (images and PDF pages drawn in the terminal), Enter
-- opens one in its macOS app, Space marks several to open together, q comes back to nvim.
--
--   files.show(dir)  yazi on dir: in a tmux window of its own when nvim runs in tmux, else in a terminal tab
--
-- A tmux window rather than a popup, because tmux passes yazi's images through to the terminal from a pane
-- (allow-passthrough, config/tmux/tmux.conf, is a pane's option) and a popup is no pane. tmux closes the window
-- when yazi quits and shows the window before it, nvim's. Outside tmux, nvim's terminal draws no images: the
-- list and Enter work.
local M = {}

function M.show(dir)
  if vim.fn.executable('yazi') == 0 then
    return vim.notify('yazi is not installed: brew bundle (Brewfile)', vim.log.levels.ERROR)
  end
  if vim.env.TMUX then
    local res = vim.system({ 'tmux', 'new-window', '-n', 'files', '-c', dir, 'yazi', dir }):wait()
    if res.code ~= 0 then vim.notify('tmux new-window: ' .. vim.trim(res.stderr or ''), vim.log.levels.ERROR) end
    return
  end
  vim.cmd.tabnew()
  local buf = vim.api.nvim_get_current_buf()
  vim.fn.jobstart({ 'yazi', dir }, {
    term = true,
    cwd = dir,
    on_exit = function()
      vim.schedule(function()
        if vim.api.nvim_buf_is_valid(buf) then vim.api.nvim_buf_delete(buf, { force = true }) end
      end)
    end,
  })
  vim.cmd.startinsert()
end

return M
