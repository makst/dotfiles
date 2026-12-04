-- A pandoc Lua filter that makes an HTML mail read well as Markdown; used by the mail reader
-- (config/nvim/lua/user/himalaya/mail.lua, html_text):
--   pandoc -f html -t gfm-raw_html --wrap=none -L config/himalaya/html.lua < message.html
-- Mail is laid out with tables, so a table's cells become plain blocks one after another (a real table of data
-- loses its grid, which a reader in a split couldn't show anyway). Pictures become their alt text, tracking
-- pixels and links around nothing go, text hidden with display:none (the preview line of a newsletter) goes,
-- and paragraphs of nothing but spaces (spacers) go. Divs and spans are unwrapped; a span the mail sets apart
-- with a border or a gap on its right gets a | or a space after it, so a row of links doesn't run together.

local function hidden(el)
  local style = (el.attributes and el.attributes.style or ''):lower():gsub('%s', '')
  return style:find('display:none') or style:find('max%-height:0') or style:find('mso%-hide:all')
end

-- blank(inlines): nothing in it but spaces, line breaks and no-break spaces
local function blank(inlines)
  return pandoc.utils.stringify(inlines):gsub('[%s\194\160\226\128\140\226\128\139\205\143]', '') == ''
end

return {
  {
    Span = function(el)
      if hidden(el) then return {} end
      -- a span set apart from the next by a border or a gap (a footer's links in a row) keeps apart as text
      local style = (el.attributes and el.attributes.style or ''):lower():gsub('%s', '')
      local out = el.content
      if style:find('border%-right:') then
        out:extend({ pandoc.Space(), pandoc.Str('|'), pandoc.Space() })
      elseif style:find('margin%-right:') or style:find('padding%-right:') then
        out:insert(pandoc.Space())
      end
      return out
    end,
    Image = function(el)
      local alt = pandoc.utils.stringify(el.caption)
      if alt == '' or alt:lower():match('^image') or alt:lower():match('logo$') then return {} end
      return pandoc.Emph(pandoc.Str('[' .. alt .. ']'))
    end,
  },
  {
    Link = function(el) if blank(el.content) then return {} end end,
    Div = function(el) if hidden(el) then return {} end return el.content end,
    Table = function(el)
      local blocks = pandoc.Blocks({})
      local function rows(list)
        for _, row in ipairs(list) do
          for _, cell in ipairs(row.cells) do blocks:extend(cell.contents) end
        end
      end
      rows(el.head.rows)
      for _, body in ipairs(el.bodies) do rows(body.head) rows(body.body) end
      rows(el.foot.rows)
      return blocks
    end,
  },
  {
    Para = function(el) if blank(el.content) then return {} end end,
    Plain = function(el) if blank(el.content) then return {} end end,
    Header = function(el) if blank(el.content) then return {} end end,
  },
}
