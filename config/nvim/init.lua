-- ShadowVim (nvim inside Xcode) sets g:shadowvim before this runs: it gets its own config, as lazy.nvim, LSP
-- and the UI plugins can't run inside Xcode
if vim.g.shadowvim then
  require('user.shadowvim')
  return
end
vim.loader.enable() -- bytecode cache, replaces impatient.nvim
require('user.base')
require('user.keymaps')
pcall(require, 'user.hidden') -- private (secrets), gitignored: lua/user/hidden/init.lua
require('user.plugins')
require('user.fzf-lua.server') -- before anything loads fzf-lua
require('user.autopairs')
require('user.base16-vim')
require('user.git')
require('user.harpoon')
require('user.indent-blankline')
require('user.lsp')
require('user.treesitter')
require('user.nvim-tree')
require('user.codetour')
require('user.outline')
require('user.fzf-lua')
require('user.tmux')
require('user.ts-autotag')
require('user.web-devicons')
require('user.flash')
require('user.grug-far')
require('user.messages')
require('user.himalaya')
require('user.slack')
require('user.lessons')
require('user.conform')
require('user.lualine')
require('user.treewalker')
require('user.tmux-navigator')
require('user.abolish')
require('user.xcodebuild')
require('user.android')
require('user.vscode')
