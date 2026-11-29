-- Slack's command and colours: :Slack [workspace] [view | source] lists what's unread (without arguments), one of
-- this Mac's views (~/.config/dotfiles/slack-views.lua) or a source (unread, channels, dms, mentions, threads,
-- saved, #channel, search), which the shell's `slack` (zsh/functions/slack.zsh) opens
-- nvim with. The colours are links to the theme's groups (the reaction chips made from them), for the list and
-- reader in user/slack/chat; the avatars', the bar's and the status line's are in user/messages/config. Loaded by
-- user/slack/init.lua.
vim.api.nvim_create_user_command('Slack', function(opts) require('user.slack.chat').command(opts.fargs) end,
  { nargs = '*', desc = 'List Slack: [workspace] [view | unread | dms | mentions | threads | … | #channel | search], what\'s unread without them' })

local function colours()
  vim.api.nvim_set_hl(0, 'SlackMarks', { link = 'DiagnosticWarn', default = true })
  vim.api.nvim_set_hl(0, 'SlackDate', { link = 'Comment', default = true })
  vim.api.nvim_set_hl(0, 'SlackChannel', { link = 'Directory', default = true })
  vim.api.nvim_set_hl(0, 'SlackThread', { link = 'Comment', default = true })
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
