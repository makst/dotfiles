-- Mail's command and colours: :Mail [account] [view | mailbox] lists a mailbox or a saved view
-- (this Mac's ~/.config/dotfiles/himalaya-views.lua; the default account's inbox without them), which the shell's `inbox` (zsh/functions/himalaya.zsh) opens nvim with. The colours are links to the
-- theme's groups, for the list and reader in user/himalaya/mail; the avatars', the bar's and the status line's are
-- in user/messages/config. Loaded by user/himalaya/init.lua.
vim.api.nvim_create_user_command('Mail', function(opts) require('user.himalaya.mail').command(opts.fargs) end,
  { nargs = '*', desc = 'List a mailbox or a view: [account] [view | mailbox], the default account\'s inbox without them' })

local function colours()
  vim.api.nvim_set_hl(0, 'MailUnread', { bold = true, default = true })
  vim.api.nvim_set_hl(0, 'MailMarks', { link = 'DiagnosticWarn', default = true })
  vim.api.nvim_set_hl(0, 'MailDate', { link = 'MessagesQuiet', default = true })
  vim.api.nvim_set_hl(0, 'MailHeader', { link = 'Keyword', default = true })
  vim.api.nvim_set_hl(0, 'MailSubject', { bold = true, default = true })
  vim.api.nvim_set_hl(0, 'MailHeaderBlock', { link = 'ColorColumn', default = true })
end
colours()
-- a colour scheme clears the groups it doesn't set
vim.api.nvim_create_autocmd('ColorScheme', { callback = colours })
