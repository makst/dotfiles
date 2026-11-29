-- Slack's command and colours: :Slack [workspace] [unread | dms | saved | #channel | search] lists what's unread
-- (without arguments), the unread DMs, the saved items, a channel or a search, which the shell's `slack` (zsh/functions/slack.zsh) opens
-- nvim with. The colours are links to the theme's groups, for the list and reader in user/slack/chat. Loaded by
-- user/slack/init.lua.
vim.api.nvim_create_user_command('Slack', function(opts) require('user.slack.chat').command(opts.fargs) end,
  { nargs = '*', desc = 'List Slack: [workspace] [unread | dms | saved | #channel | search], what\'s unread without them' })

local function colours()
  vim.api.nvim_set_hl(0, 'SlackMarks', { link = 'DiagnosticWarn', default = true })
  vim.api.nvim_set_hl(0, 'SlackDate', { link = 'Comment', default = true })
  vim.api.nvim_set_hl(0, 'SlackChannel', { link = 'Directory', default = true })
  vim.api.nvim_set_hl(0, 'SlackFrom', { link = 'Identifier', default = true })
  vim.api.nvim_set_hl(0, 'SlackThread', { link = 'Comment', default = true })
end
colours()
-- a colour scheme clears the groups it doesn't set
vim.api.nvim_create_autocmd('ColorScheme', { callback = colours })
