-- nvim's own options, before any plugin: encoding, leader, clipboard, indent. Loaded by config/nvim/init.lua.
-- No `autocmd!` at start: it would also wipe what a UI registers before the config runs (ShadowVim waits on its
-- VimEnter autocmd and never attaches). ,re clears them instead, in reload_nvim_conf below.
local group = vim.api.nvim_create_augroup('user.base', { clear = true })

vim.scriptencoding = 'utf-8'
vim.opt.encoding = 'utf-8'
vim.opt.fileencoding = 'utf-8'

vim.opt.clipboard = 'unnamedplus'

vim.wo.number = true

vim.opt.title = true
vim.opt.autoindent = true
vim.opt.smartindent = true
vim.opt.hlsearch = true
vim.opt.backup = false
vim.opt.showcmd = true
vim.opt.cmdheight = 1
vim.opt.laststatus = 2
vim.opt.expandtab = true
vim.opt.scrolloff = 10
vim.opt.shell = 'zsh'
vim.opt.backupskip = { '/tmp/*', '/private/tmp/*' }
vim.opt.inccommand = 'split'
vim.opt.ignorecase = true -- Case insensitive searching UNLESS /C or capital in search
vim.opt.smarttab = true
vim.opt.breakindent = true
vim.opt.shiftwidth = 2
vim.opt.tabstop = 2
vim.opt.wrap = false -- No Wrap lines
vim.opt.signcolumn = 'yes'
-- .nvim.lua / .nvimrc / .exrc in the start folder or above it loads at start; nvim asks once to trust each
vim.opt.exrc = true
vim.opt.backspace = { 'start', 'eol', 'indent' }
vim.opt.path:append { '**' } -- Finding files - Search down into subfolders
vim.opt.wildignore:append { '*/node_modules/*' }

vim.opt.cursorline = true
vim.opt.termguicolors = true
vim.opt.winblend = 0
vim.opt.wildoptions = 'pum'
vim.opt.pumblend = 5
-- no 'background' here: nvim sets it from the terminal's colours, and lua/user/base16-vim/config.lua loads the
-- scheme for it

-- display hidden characters
-- turn it on with ':set list', turn it off with ':set nolist'
vim.opt.listchars = { space = '·', eol = '$', tab = '>-', extends = '>', precedes = '<' }

-- Turn off paste mode when leaving insert
vim.api.nvim_create_autocmd('InsertLeave', {
  group = group,
  pattern = '*',
  command = 'set nopaste'
})

-- Reload files changed outside nvim (agents, git) when coming back to nvim, its tmux pane or a buffer.
-- 'autoread' alone only acts once something checks the timestamps.
vim.api.nvim_create_autocmd({ 'FocusGained', 'BufEnter', 'CursorHold', 'TermLeave' }, {
  group = group,
  pattern = '*',
  callback = function()
    if vim.fn.getcmdwintype() == '' then vim.cmd('checktime') end
  end,
})

-- Add asterisks in block comments
vim.opt.formatoptions:append { 'r' }


vim.cmd [[ set grepprg=rg\ --vimgrep ]]
------------
-- Functions
------------
-- https://www.reddit.com/r/neovim/comments/puuskh/comment/huozjda/?utm_source=reddit&utm_medium=web2x&context=3
function _G.reload_nvim_conf()
  for name, _ in pairs(package.loaded) do
    if name:match('^user') then
      package.loaded[name] = nil
    end
  end

  -- the config's ungrouped autocmds, so dofile doesn't add them twice; not in ShadowVim, whose own keep it in sync
  if not vim.g.shadowvim then vim.cmd('autocmd!') end
  dofile(vim.env.MYVIMRC)
  vim.notify('Nvim configuration reloaded!', vim.log.levels.INFO)
end
