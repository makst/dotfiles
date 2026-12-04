-- Slack's command and colours: :Slack [workspace] [view | source] lists what's unread (without arguments), one of
-- this Mac's views (~/.config/dotfiles/slack-views.lua) or a source (unread, threads, saved, #channel, search;
-- dms, channels or mentions: the unread list with that filter alone on), which the shell's `slack`
-- (zsh/functions/slack.zsh) opens
-- nvim with. The colours are links to the theme's groups (the reaction chips made from them), for the list and
-- reader in user/slack/chat; the avatars', the bar's and the status line's are in user/messages/config. The
-- vim.g.slack_prefetch setting (below) turns the background refresh of the views at start-up off. Loaded by
-- user/slack/init.lua.
vim.api.nvim_create_user_command('Slack', function(opts) require('user.slack.chat').command(opts.fargs) end,
  { nargs = '*', desc = 'List Slack: [workspace] [view | unread | dms | mentions | threads | … | #channel | search], what\'s unread without them' })

-- vim.g.slack_prefetch: true (the default) asks Slack for this Mac's views in the background a few seconds after
-- nvim starts, one after another, and keeps the answers in the messages cache (user/messages/cache), so each
-- list opens at once with its last answer (user/slack/chat, prefetch). false: lists are asked only when opened.
-- Only an nvim with a UI that was started without files and not as a pager (stdin a terminal, as the attached UI reports it) asks here, and
-- one that opens a Slack list asks when it does; only one nvim at a time holds the cache's prefetch lock. The
-- same nvims start user/messages/watch, the background asks of mail and Slack (not turned off by this setting).
-- Nothing happens without slackcli or a logged-in workspace, and nothing is said unless Slack answers with an
-- error.
if vim.g.slack_prefetch == nil then vim.g.slack_prefetch = true end
vim.api.nvim_create_autocmd('VimEnter', { once = true, callback = function()
  if vim.fn.argc() > 0 then return end
  vim.defer_fn(function()
    -- the attached UI says whether nvim's stdin is a terminal (this process's own stdin is the TUI's pipe)
    local ui = vim.api.nvim_list_uis()[1]
    if ui and ui.stdin_tty then
      require('user.slack.chat').prefetch()
      -- the same nvims keep an eye on mail and Slack in the background (who is waiting on you)
      require('user.messages.watch').start()
    end
  end, 5000)
end })

local function colours()
  vim.api.nvim_set_hl(0, 'SlackDate', { link = 'MessagesQuiet', default = true })
  -- the channel column of a list: quiet, the sender and the text are what you read
  vim.api.nvim_set_hl(0, 'SlackListChannel', { link = 'MessagesQuiet', default = true })
  vim.api.nvim_set_hl(0, 'SlackThread', { link = 'Comment', default = true })
  -- a channel's line between what's new and what's read, in the mentions' warning colour
  vim.api.nvim_set_hl(0, 'SlackNew', { link = 'MessagesBadgeMention', default = true })
  -- the reader's text, drawn by user/slack/mrkdwn: the readers' shared groups (user/messages/config); mentions in
  -- the accent
  for _, name in ipairs({ 'Bold', 'Italic', 'Strike', 'Code', 'Link', 'QuoteBar' }) do
    vim.api.nvim_set_hl(0, 'Slack' .. name, { link = 'Messages' .. name, default = true })
  end
  vim.api.nvim_set_hl(0, 'SlackMention', { link = 'Directory', default = true })
  -- a reaction's chip: on the colour of the cursor line; yours in the accent, with an underline
  vim.api.nvim_set_hl(0, 'SlackReaction', { link = 'CursorLine', default = true })
  local function hl(name) return vim.api.nvim_get_hl(0, { name = name, link = false }) end
  local chip, accent = hl('CursorLine'), hl('Directory')
  vim.api.nvim_set_hl(0, 'SlackReactionMine', { bg = chip.bg, ctermbg = chip.ctermbg, fg = accent.fg,
    ctermfg = accent.ctermfg, bold = true, underline = true })
end
colours()
-- a colour scheme clears the groups it doesn't set
vim.api.nvim_create_autocmd('ColorScheme', { callback = colours })
