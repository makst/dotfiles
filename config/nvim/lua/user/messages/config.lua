-- The colours of mail's and Slack's messages (user/messages/look): six hues for the avatars and the names, the
-- current-message bar, day lines, the status line and the winbar of the focused window, and the sidebar's
-- (user/messages/sidebar): section headers, unread entries, the current entry and the badges. Each is made from the
-- theme's own groups when a colour scheme loads (never a colour of its own), so they follow the base16 theme.
-- Also :Messages clear-cache [tool], which empties the messages cache (user/messages/cache). Loaded by
-- user/messages/init.lua.
local function colours()
  local function hl(name) return vim.api.nvim_get_hl(0, { name = name, link = false }) end
  local normal, bar, accent = hl('Normal'), hl('StatusLine'), hl('Directory')
  local function set(name, spec) vim.api.nvim_set_hl(0, name, spec) end
  -- the hues, by the theme group each takes its colour from: red, yellow, green, cyan, blue, magenta
  local from = { 'DiagnosticError', 'DiagnosticWarn', 'DiagnosticOk', 'DiagnosticInfo', 'DiagnosticHint', 'Statement' }
  for i, group in ipairs(from) do
    local c = hl(group)
    set('MessagesAvatar' .. i, { fg = normal.bg, ctermfg = normal.ctermbg or 0, bg = c.fg, ctermbg = c.ctermfg, bold = true })
    set('MessagesName' .. i, { fg = c.fg, ctermfg = c.ctermfg, bold = true })
  end
  set('MessagesBar', { link = 'DiagnosticOk' })
  set('MessagesDay', { link = 'Comment' })
  -- the focused window's bar in the accent, the other one dim
  set('MessagesWinBar', { fg = normal.bg, ctermfg = normal.ctermbg or 0, bg = accent.fg, ctermbg = accent.ctermfg, bold = true })
  set('MessagesWinBarNC', { link = 'Comment' })
  -- the sidebar: a header in the accent, unread entries bold, the current one marked by MessagesBar and bold; a
  -- badge on the accent like the avatars, one that counts mentions on the warning colour
  local warn = hl('DiagnosticWarn')
  set('MessagesSideHead', { fg = accent.fg, ctermfg = accent.ctermfg, bold = true })
  set('MessagesSideUnread', { bold = true })
  set('MessagesSideCurrent', { bold = true, underline = false })
  set('MessagesSideNote', { link = 'Comment' })
  set('MessagesBadge', { fg = normal.bg, ctermfg = normal.ctermbg or 0, bg = accent.fg, ctermbg = accent.ctermfg, bold = true })
  set('MessagesBadgeMention', { fg = normal.bg, ctermfg = normal.ctermbg or 0, bg = warn.fg, ctermbg = warn.ctermfg, bold = true })
  set('MessagesStatus', { link = 'StatusLine' })
  set('MessagesStatusNC', { link = 'StatusLineNC' })
  set('MessagesMode', { fg = normal.bg, ctermfg = normal.ctermbg or 0, bg = accent.fg, ctermbg = accent.ctermfg, bold = true })
  for name, group in pairs({ Ok = 'DiagnosticOk', Busy = 'DiagnosticWarn', Err = 'DiagnosticError' }) do
    local c = hl(group)
    set('MessagesStatus' .. name, { fg = c.fg, ctermfg = c.ctermfg, bg = bar.bg, ctermbg = bar.ctermbg, bold = true })
  end
end
colours()
-- a colour scheme clears the groups it doesn't set
vim.api.nvim_create_autocmd('ColorScheme', { callback = colours })

vim.api.nvim_create_user_command('Messages', function(opts)
  local sub, tool = opts.fargs[1], opts.fargs[2]
  if sub ~= 'clear-cache' then return vim.notify('Messages: clear-cache [tool]', vim.log.levels.ERROR) end
  require('user.messages.cache').clear(tool)
  vim.notify('Messages cache cleared' .. (tool and (' for ' .. tool) or ''), vim.log.levels.INFO)
end, { nargs = '+', desc = 'Messages clear-cache [slack | mail]: forget what mail and Slack kept on disk',
  complete = function(_, line)
    if #vim.split(line, '%s+') <= 2 then return { 'clear-cache' } end
    return require('user.messages.cache').tools()
  end })
