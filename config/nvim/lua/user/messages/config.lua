-- The colours of mail's and Slack's messages (user/messages/look): six hues for the initials and the names, a quiet
-- colour for what rarely needs you (bots, times), day lines in bold with a faint rule, the current-message bar,
-- the status line and the winbar of the focused window, the readers' text (bold, italic, code, links, a quote's
-- bar), and the sidebar's (user/messages/sidebar): section headers, unread entries, the current entry and the
-- counts. Each is made from the theme's own groups when a colour scheme loads (never a colour
-- of its own), so they follow the base16 theme. One rule keeps it calm: a filled block means "here, now" (the
-- focused winbar, the mode); counts and initials are coloured text, and a colour of its own is kept for mentions.
-- Also :Messages clear-cache [tool], which empties the messages cache (user/messages/cache). Loaded by
-- user/messages/init.lua.
local function colours()
  local function hl(name) return vim.api.nvim_get_hl(0, { name = name, link = false }) end
  local normal, bar, accent, comment = hl('Normal'), hl('StatusLine'), hl('Directory'), hl('Comment')
  local function set(name, spec) vim.api.nvim_set_hl(0, name, spec) end
  -- the hues, by the theme group each takes its colour from: red, yellow, green, cyan, blue, magenta
  local from = { 'DiagnosticError', 'DiagnosticWarn', 'DiagnosticOk', 'DiagnosticInfo', 'DiagnosticHint', 'Statement' }
  for i, group in ipairs(from) do
    local c = hl(group)
    set('MessagesAvatar' .. i, { fg = c.fg, ctermfg = c.ctermfg, bold = true })
    set('MessagesName' .. i, { fg = c.fg, ctermfg = c.ctermfg, bold = true })
  end
  -- the quiet colour: the comment's, without the italic a theme may give comments
  local quiet = { fg = comment.fg, ctermfg = comment.ctermfg }
  set('MessagesQuiet', quiet)
  set('MessagesBar', { link = 'DiagnosticOk' })
  -- a day line in the text colour and bold, so the days stand out of the quiet rows; its rule quiet
  set('MessagesDay', { fg = normal.fg, ctermfg = normal.ctermfg, bold = true })
  set('MessagesDayRule', quiet)
  -- the focused window's bar in the accent, the other one dim
  set('MessagesWinBar', { fg = normal.bg, ctermfg = normal.ctermbg or 0, bg = accent.fg, ctermbg = accent.ctermfg, bold = true })
  set('MessagesWinBarNC', { link = 'Comment' })
  -- the sidebar: section headers quiet (labels, not entries), unread entries bold, the current one marked by
  -- MessagesBar and bold; a count in bold text, one that counts mentions in the warning colour
  local warn = hl('DiagnosticWarn')
  set('MessagesSideHead', { fg = comment.fg, ctermfg = comment.ctermfg, bold = true })
  set('MessagesSideUnread', { bold = true })
  set('MessagesSideCurrent', { bold = true, underline = false })
  set('MessagesSideNote', { link = 'Comment' })
  set('MessagesBadge', { fg = normal.fg, ctermfg = normal.ctermfg, bold = true })
  set('MessagesBadgeMention', { fg = warn.fg, ctermfg = warn.ctermfg, bold = true })
  -- a reader's text, drawn by user/slack/mrkdwn and user/messages/markdown: the markup's styles, links underlined
  -- in the accent, code in the theme's string colour, a quote's bar quiet
  set('MessagesBold', { bold = true })
  set('MessagesItalic', { italic = true })
  set('MessagesStrike', { strikethrough = true })
  set('MessagesCode', { link = 'String' })
  set('MessagesLink', { fg = accent.fg, ctermfg = accent.ctermfg, underline = true })
  set('MessagesQuoteBar', quiet)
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
