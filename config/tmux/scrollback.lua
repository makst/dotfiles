-- nvim's side of `scrollback open` (config/tmux/scrollback, tmux's prefix v): sourced with -S by the nvim
-- that shows a pane's history, with g:scrollback_marks naming the file of line numbers `scrollback text`
-- printed: first where the last command's output starts (0 for none), then each prompt's line. It makes the
-- buffer read-only and unmodifiable, puts the cursor at the top of the last output (or the end) and gives the
-- buffer three keys: [[ / ]] the previous / next prompt, as in tmux's copy mode and nvim's mail and Slack,
-- and q to close. They are the buffer's own, so they are here with the tool that opens it rather than in a
-- keymaps.lua of nvim's config (docs/design.md, "Exceptions say why"). To try it on any file:
-- `nvim --cmd "let g:scrollback_marks = '<marks>'" -S config/tmux/scrollback.lua <file>`.

local marks = {}
local ok, lines = pcall(io.lines, vim.g.scrollback_marks or '')
if ok then
  for line in lines do
    marks[#marks + 1] = tonumber(line)
  end
end
local start = table.remove(marks, 1) or 0

vim.bo.readonly = true
vim.bo.modifiable = false
vim.bo.swapfile = false

-- jump(dir): to the [count]th prompt line above (-1) or below (1) the cursor, if there is one
local function jump(dir)
  local cur = vim.fn.line('.')
  for _ = 1, vim.v.count1 do
    local found
    for i = dir > 0 and 1 or #marks, dir > 0 and #marks or 1, dir do
      if (dir > 0 and marks[i] > cur) or (dir < 0 and marks[i] < cur) then
        found = marks[i]
        break
      end
    end
    if not found then break end
    cur = found
  end
  vim.cmd("normal! m'")
  vim.api.nvim_win_set_cursor(0, { cur, 0 })
end

vim.keymap.set('n', '[[', function() jump(-1) end, { buffer = true, desc = 'Previous prompt' })
vim.keymap.set('n', ']]', function() jump(1) end, { buffer = true, desc = 'Next prompt' })
vim.keymap.set('n', 'q', '<Cmd>quit!<CR>', { buffer = true, desc = 'Close the history' })

if start > 0 and start <= vim.fn.line('$') then
  vim.api.nvim_win_set_cursor(0, { start, 0 })
  vim.cmd('normal! zt')
else
  vim.cmd('normal! G')
end
