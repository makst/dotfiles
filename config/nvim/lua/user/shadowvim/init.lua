-- nvim inside Xcode (ShadowVim, docs/vim-keys.md, "Config"): the config ShadowVim's background nvim gets instead
-- of the full one. Loaded by config/nvim/init.lua when g:shadowvim is set, which ShadowVim does before
-- init.lua runs. No lazy.nvim, LSP or UI plugins: nothing nvim draws reaches Xcode, only the text and the
-- cursor. nvim's own options and plain keys come from user.base and user.keymaps, the keys that need Xcode
-- (pickers, splits, LSP) from user/shadowvim/keymaps.lua. Try it: open ShadowVim, focus an Xcode editor,
-- press `,re` after an edit here.
-- No netrw (the full config has none either: nvim-tree turns it off). For a Swift package Xcode sometimes names
-- the package folder as the document; netrw would open that read-only and ShadowVim fails with "Buffer is not
-- 'modifiable'" on every sync.
vim.g.loaded_netrw = 1
vim.g.loaded_netrwPlugin = 1

require('user.base')
require('user.keymaps')

-- nvim-surround has no UI, so it runs here too, from lazy.nvim's copy (the version in lazy-lock.json)
local surround = vim.fn.stdpath('data') .. '/lazy/nvim-surround'
if vim.uv.fs_stat(surround) then
  vim.opt.rtp:prepend(surround)
  require('nvim-surround').setup({})
end

require('user.shadowvim.keymaps')
