-- Mail's command and colours: :Mail [account] [view | mailbox] lists a mailbox or a saved view
-- (this Mac's ~/.config/dotfiles/himalaya-views.lua; the default account's inbox without them), which the shell's `inbox` (zsh/functions/himalaya.zsh) opens nvim with. The colours are links to the
-- theme's groups, for the list and reader in user/himalaya/mail; the avatars', the bar's, the status line's and the
-- reader's text (MessagesBold, MessagesLink, MessagesQuoteBar …, drawn by user/messages/markdown) are in
-- user/messages/config. Loaded by user/himalaya/init.lua.
vim.api.nvim_create_user_command('Mail', function(opts) require('user.himalaya.mail').command(opts.fargs) end,
  { nargs = '*', desc = 'List a mailbox or a view: [account] [view | mailbox], the default account\'s inbox without them' })

local function colours()
  vim.api.nvim_set_hl(0, 'MailUnread', { bold = true, default = true })
  vim.api.nvim_set_hl(0, 'MailMarks', { link = 'MessagesQuiet', default = true })
  vim.api.nvim_set_hl(0, 'MailDate', { link = 'MessagesQuiet', default = true })
  vim.api.nvim_set_hl(0, 'MailSubject', { bold = true, default = true })
  -- the • of an unread mail a person sent to your own address, and the line above what you saw last time: the
  -- colour of Slack's mentions and of its new line
  vim.api.nvim_set_hl(0, 'MailToMe', { link = 'MessagesBadgeMention', default = true })
  vim.api.nvim_set_hl(0, 'MailNew', { link = 'MessagesBadgeMention', default = true })
end
colours()
-- a colour scheme clears the groups it doesn't set
vim.api.nvim_create_autocmd('ColorScheme', { callback = colours })
