-- nvim's keys inside Xcode (ShadowVim): each key that needs something nvim can't show there presses Xcode's own
-- shortcut for the same action (SVPress). Loaded by user/shadowvim/init.lua, after user.keymaps, so a key here
-- replaces the plain-nvim one. The shortcuts are Xcode's defaults (Settings → Key Bindings); a key with no
-- Xcode action is left out and listed in docs/vim-keys.md, "Shared keys".
-- Gotcha: ShadowVim hands ⌃ keys and plain keys to nvim, ⌘ keys straight to Xcode, and Insert mode to Xcode,
-- so `jj` (an imap) never reaches nvim.

-- press('<C-D-j>', …): Xcode gets the shortcuts one after another (C- ⌃, M- ⌥, S- ⇧, D- ⌘)
local function press(...)
  local keys = { ... }
  return function()
    for _, k in ipairs(keys) do vim.cmd.SVPress(k) end
  end
end

local function map(modes, lhs, rhs, desc)
  vim.keymap.set(modes, lhs, rhs, { desc = 'Xcode: ' .. desc })
end

-- Search: Xcode's find bar, as ShadowVim shows no command line (`*` and `#` stay nvim's)
map('n', '/', press('<D-f>'), 'find in this file')
map('n', '?', press('<D-f>'), 'find in this file')
map('n', 'n', press('<D-g>'), 'next match')
map('n', 'N', press('<S-D-g>'), 'previous match')

-- Pickers (;) → Xcode's panels
map('n', ';f', press('<S-D-o>'), 'find a file (Open Quickly)')
map('n', ';w', press('<S-D-o>'), 'symbols in the project (Open Quickly)')
map('n', ';d', press('<C-6>'), 'symbols in this file')
map('n', ';r', press('<S-D-f>'), 'grep the project')
map('n', ';s', press('<C-S-D-f>'), 'the word under the cursor in the project')
map('n', ';g', press('<D-2>'), 'changed files (Source Control navigator)')
map('n', ';e', press('<D-5>'), 'diagnostics (Issue navigator)')

-- Code
map('n', 'gd', press('<C-D-j>'), 'go to definition')
map('n', 'gr', press('<C-S-D-f>'), 'references (Find Selected Symbol)')
map('n', 'ga', press('<S-D-a>'), 'code actions')
map('n', '<leader>rn', press('<C-D-e>'), 'rename in this scope (Edit All in Scope)')
map('n', ']d', press("<D-'>"), 'next issue')
map('n', '[d', press("<S-D-'>"), 'previous issue')
map('n', '<leader>hd', press('<M-LeftMouse>'), 'hover docs (Quick Help)')
map('n', 'gcc', press('<D-/>'), 'comment the line')
map('x', 'gc', press('<D-/>'), 'comment the selection')
map('n', '<leader>so', press('<C-6>'), 'outline')
map('n', '<leader>sr', press('<M-S-D-f>'), 'search and replace in the project')
map('n', '<leader>xx', press('<D-5>'), 'all diagnostics')

-- Files, tabs and editors (Xcode's splits)
map('n', '<leader>e', press('<D-1>'), 'file tree (Project navigator)')
map('n', '<leader>f', press('<S-D-j>'), 'this file in the tree')
map('n', '<leader>w', press('<D-s>'), 'save')
map('n', '<leader>q', press('<C-S-D-w>'), 'close this editor')
map('n', '<leader>bd', press('<D-w>'), 'close this tab')
map('n', ']b', press('<S-D-]>'), 'next tab')
map('n', '[b', press('<S-D-[>'), 'previous tab')
map('n', '<leader>bb', press('<C-D-Left>'), 'back to the last file')
map('n', '<C-o>', press('<C-D-Left>'), 'back')
map('n', '<C-i>', press('<C-D-Right>'), 'forward')
map('n', '<leader>sv', press('<C-D-t>'), 'split to the right')
map('n', '<leader>ss', press('<C-M-D-t>'), 'split below')
map('n', '<leader>z', press('<C-S-D-CR>'), 'zoom the editor, and back')
map('n', '<Space>', press('<C-`>'), 'next editor, cycling')
-- ⌘J asks which editor to move to; h/j/k/l and Return answer it
for _, dir in ipairs({ 'h', 'j', 'k', 'l' }) do
  map('n', '<C-' .. dir .. '>', press('<D-j>', dir, '<CR>'), 'to the editor ' .. dir)
end

-- Build, run, test (,i as xcodebuild.nvim in user/xcodebuild/keymaps.lua) and the debugger (,d as the IDEs)
map('n', '<leader>ib', press('<D-b>'), 'build')
map('n', '<leader>ir', press('<D-r>'), 'build and run')
map('n', '<leader>it', press('<D-u>'), 'run the tests')
map('n', '<leader>ix', press('<D-.>'), 'stop')
map('n', '<leader>db', press('<D-\\>'), 'toggle a breakpoint')
map('n', '<leader>ds', press('<D-r>'), 'start debugging')
map('n', '<leader>dc', press('<C-D-y>'), 'continue')
map('n', '<leader>dn', press('<F6>'), 'step over')
map('n', '<leader>di', press('<F7>'), 'step into')
map('n', '<leader>du', press('<F8>'), 'step out')
map('n', '<leader>dx', press('<D-.>'), 'stop')
