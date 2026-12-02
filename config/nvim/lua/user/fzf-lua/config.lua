-- fzf-lua: every picker in nvim (the ; keys in user/fzf-lua/keymaps, codetour's in user/codetour/picker,
-- vim.ui.select, xcodebuild's) runs the real fzf, so it looks and behaves like the shell's and tmux's: fzf
-- reads config/fzf/fzfrc (FZF_DEFAULT_OPTS_FILE, from config/fzf/fzf.zsh) for the frame, colours and keys, and
-- the normal mode (jj, j/k, q), the prompts and the name on the frame are the tmux pickers' (picker_modes in
-- config/tmux/picker.zsh).
local status, fzf = pcall(require, 'fzf-lua')
if (not status) then return end

local keymaps = require('user.fzf-lua.keymaps')

local M = {}

-- picker_modes, from the file the tmux pickers source; ~/.config/nvim is a link into the repo
local picker_zsh = vim.fn.fnamemodify(vim.uv.fs_realpath(vim.fn.stdpath('config')) or '', ':h') .. '/tmux/picker.zsh'
local modes_cache = {}

-- modes(name, keys) -> fzf_args
-- fzf's options for the picker's two modes, opening ready to type, with the prompt "❯ ". keys are the
-- picker's own normal-mode keys, each with the key it presses (e.g. 'd:alt-d'). Quitting goes through fzf-lua's
-- esc action, which keeps the query for ;; (resume); ? in normal mode presses f1 (keymaps.help_actions). Asked from zsh once per name and kept: picker_modes is
-- the one definition of these keys.
local function modes(name, keys)
  local id = name .. '\0' .. (keys or '')
  if modes_cache[id] == nil then
    local out = vim.fn.filereadable(picker_zsh) == 1 and vim.system({ 'zsh', '-fc',
      'source "$1" && picker_modes "$2" insert "$3" "print(esc)+accept" "trigger(f1)" && print -rNn -- $reply', 'zsh', picker_zsh, name, keys or '',
    }):wait() or { code = 1 }
    local args = {}
    if out.code == 0 then
      for _, arg in ipairs(vim.split(out.stdout, '\0', { plain = true })) do
        table.insert(args, fzf.libuv.shellescape(arg))
      end
    end
    modes_cache[id] = args
  end
  return modes_cache[id]
end

-- picker(name, opts, keys) -> opts
-- A picker's options: opts with the prompt "❯ ", its name on the frame and the two modes (see modes).
function M.picker(name, opts, keys)
  return vim.tbl_extend('force', opts or {}, { prompt = '❯ ', fzf_args = modes(name, keys) })
end

-- keys(): every key with a desc in normal, visual, operator-pending, insert and terminal mode, as "mode  key
-- desc", searched by key and desc (;?): this buffer's own first (a Slack list's, the file tree's), the header
-- saying how many, then the rest. Enter presses a normal-mode key.
-- fzf-lua's keymaps picker can't leave out the keys without a desc.
function M.keys()
  local entries, keys, seen, here = {}, {}, {}, 0
  local colour = { n = 'blue', x = 'magenta', o = 'yellow', i = 'red', t = 'green' }
  for _, mode in ipairs({ 'n', 'x', 'o', 'i', 't' }) do
    for i, list in ipairs({ vim.api.nvim_buf_get_keymap(0, mode), vim.api.nvim_get_keymap(mode) }) do
      for _, key in ipairs(list) do
        local id = mode .. key.lhs
        if key.desc and key.desc ~= '' and not seen[id] then
          seen[id] = true
          table.insert(keys, { mode = mode, lhs = key.lhs, desc = key.desc, buffer = i == 1 })
          if i == 1 then here = here + 1 end
        end
      end
    end
  end
  -- the buffer's own keys first (a Slack list's, a file tree's), then every other one, each part by desc
  table.sort(keys, function(a, b)
    if a.buffer ~= b.buffer then return a.buffer end
    return a.desc < b.desc
  end)
  for idx, key in ipairs(keys) do
    table.insert(entries, string.format('%d\t%s  %-14s  %s', idx,
      fzf.utils.ansi_codes[colour[key.mode]](key.mode), key.lhs:gsub(' ', '<Space>'), key.desc))
  end
  fzf.fzf_exec(entries, M.picker('keys', {
    fzf_opts = { ['--delimiter'] = '\t', ['--with-nth'] = '2..', ['--no-multi'] = true,
      ['--header'] = here > 0 and ('this buffer’s ' .. here .. ' keys first, then the other ' .. (#keys - here)) or nil },
    actions = {
      enter = function(selected)
        local key = selected[1] and keys[tonumber(selected[1]:match('^%d+'))]
        if key and key.mode == 'n' then
          vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(key.lhs, true, false, true), 'm', false)
        end
      end,
    },
  }))
end

local rg_opts ='--hidden --glob=!.git/ --column --line-number --no-heading --color=always --smart-case --max-columns=4096 -e'

fzf.setup {
  -- fzf-lua's default profile without 'hide', whose Esc hides the picker in nvim before fzf sees it: Esc is
  -- picker_modes' (clear the filter, then quit), and ;; starts the last picker again with its query
  'border-fused',
  -- the prompt and the list in fzf's one frame (fzfrc, which fzf-lua's border-fused turns off: fzf_opts below
  -- turns it on again), the preview beside it on the right, as in the tmux pickers
  winopts = {
    height = 0.9,
    width = 0.85,
    border = 'none',
    preview = {
      layout = 'horizontal',
      horizontal = 'right:55%',
      border = 'rounded',
    },
  },
  -- fzfrc's colours (ANSI, so they follow the theme) and its own height inside the window
  fzf_colors = false,
  fzf_opts = { ['--height'] = '100%', ['--cycle'] = true, ['--border'] = 'rounded' },
  keymap = keymaps.picker_keys,
  actions = { files = keymaps.file_actions },
  files = { cwd_prompt = false },
  buffers = { actions = keymaps.buffer_actions },
  grep = { rg_opts = rg_opts },
  -- vim.ui.select's own prompt names it, e.g. "Start emulator"
  defaults = vim.tbl_extend('force', M.picker('pick'), { actions = keymaps.help_actions }),
}

fzf.register_ui_select(function(ui_opts)
  local name = (ui_opts.prompt or 'pick'):gsub('[%s:>]+$', '')
  return M.picker(name ~= '' and name or 'pick')
end)

return M
