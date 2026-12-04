-- completion: blink.cmp, with the language server, file paths, snippets and words in the buffer as sources, and
-- in a Slack or mail write buffer the people, channels, emoji and addresses being written (user/slack/complete,
-- user/himalaya/complete).
-- Snippets are friendly-snippets, expanded by nvim's own vim.snippet. blink.cmp also hands its capabilities
-- to every language server (its plugin/ file calls vim.lsp.config('*')). Loaded by user/lsp/blink/init.lua.
local status, blink = pcall(require, 'blink.cmp')
if (not status) then return end

blink.setup({
  keymap = require('user.lsp.blink.keymaps'),
  completion = {
    list = { selection = { preselect = false, auto_insert = true } },
    menu = { border = 'rounded' },
    documentation = { auto_show = true, window = { border = 'rounded' } },
    ghost_text = { enabled = true, show_without_selection = true },
  },
  signature = { enabled = true, window = { border = 'rounded' } },
  sources = {
    -- slack_write and mail_write are ours: they answer only in a Slack or mail write buffer (their own enabled)
    default = { 'slack_write', 'mail_write', 'lsp', 'path', 'snippets', 'buffer' },
    providers = {
      snippets = { opts = { extended_filetypes = { typescript = { 'javascript' } } } },
      -- @people, #channels and :emoji while writing a Slack message (user/slack/complete)
      slack_write = { name = 'Slack', module = 'user.slack.complete', score_offset = 100 },
      -- the addresses of a mail's To:, Cc: and Bcc: lines (user/himalaya/complete)
      mail_write = { name = 'Mail', module = 'user.himalaya.complete', score_offset = 100 },
    },
  },
})
