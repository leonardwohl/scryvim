--- Saved counts in the deck file: `// <label> (<query>)` comment lines (or
--- the older `// count <label>: <query>`) show how many deck cards match
--- their query, refreshed as the deck changes. The total shows in front of
--- the label, right after the comment marker: `// [40] Red sources (...)`,
--- so a long query can't push it out of view.
--- `// count mana symbols` lines show the deck's mana symbols by type, and
--- `// count cards` lines the deck's size.
local attach = require('scryvim.attach')
local colors = require('scryvim.colors')
local config = require('scryvim.config')
local count = require('scryvim.count')
local data = require('scryvim.data')
local parse = require('scryvim.parse')
local render = require('scryvim.render')
local symbols = require('scryvim.symbols')

local M = {}

M.ns = vim.api.nvim_create_namespace('scryvim.tally')

--- Quiet time after an edit before asking Scryfall, so half-typed card
--- names and queries are not sent.
M.DEBOUNCE_MS = 1000

local function cards_text(stats)
  local breakdown = stats.lands
    and stats.cards > 0
    and render.plural(stats.lands, 'land') .. '  ' .. render.plural(stats.cards - stats.lands, 'nonland')
  return render.plural(stats.cards, 'card'), breakdown or nil
end

--- `60 cards` and `24 lands  36 nonlands` for the deck `entries`. The
--- breakdown is nil until the card data is loaded, since lands need it.
---@param entries { name: string, count: integer }[]
---@return string total, string|nil breakdown
function M.cards(entries)
  return cards_text(count.stats(entries, data.ready() and data.get or nil))
end

local function mark(buf, row, virt_text, col)
  vim.api.nvim_buf_set_extmark(buf, M.ns, row, col or 0, {
    virt_text = virt_text,
    virt_text_pos = col and 'inline' or 'eol',
    hl_mode = 'combine',
  })
end

-- `shown[buf][query]` = the last total drawn for that count line's query,
-- kept on the line while its recount is under way.
local shown = {}

-- Byte column just past the comment marker and its spaces, where a count
-- line's total goes.
local function label_col(line)
  local col = line:match('^%s*//%s*()') or line:match('^%s*#%s*()')
  return col - 1
end

-- Recount every count line in `buf`. `current()` turns false once the
-- buffer changes or detaches.
local function render(buf, current)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local rows, mana_rows, card_rows = {}, {}, {}
  for i, line in ipairs(lines) do
    local p = parse.parse(line)
    if p.count == 'query' then
      rows[#rows + 1] = { row = i - 1, col = label_col(line), query = p.query }
    elseif p.count == 'mana' then
      mana_rows[#mana_rows + 1] = i - 1
    elseif p.count == 'cards' then
      card_rows[#card_rows + 1] = i - 1
    end
  end
  if #rows == 0 and #mana_rows == 0 and #card_rows == 0 then
    vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
    return
  end
  -- Counting before the card data loads would ask Scryfall about typed
  -- names, then ask again about full names once it loads.
  local waiting = false
  if #rows > 0 then
    data.ensure()
    waiting = data.loading()
  end
  local entries = count.entries(lines, data.get)
  local stats = count.stats(entries, data.ready() and data.get or nil)
  -- Mana symbols are counted locally, so they wait for the card data.
  local mana = stats.mana and colors.virt_text(symbols.format(stats.mana), 'LspInlayHint', config.get().colors)
  local total, breakdown = cards_text(stats)
  local cards = { { breakdown and total .. '  ' .. breakdown or total, 'LspInlayHint' } }
  local results = {}
  for b in pairs(shown) do
    if not vim.api.nvim_buf_is_valid(b) then
      shown[b] = nil
    end
  end
  local last = shown[buf] or {}
  shown[buf] = last

  local function draw()
    vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
    for j, row in ipairs(rows) do
      local res = results[j]
      if not res then
        -- Still counting (or waiting for the card data): the last total.
        if last[row.query] then
          mark(buf, row.row, { { ('[%d] '):format(last[row.query]), 'LspInlayHint' } }, row.col)
        end
      elseif res.err then
        mark(buf, row.row, { { res.err, 'DiagnosticError' } })
      else
        mark(buf, row.row, { { ('[%d] '):format(res.result.total), 'LspInlayHint' } }, row.col)
      end
    end
    if mana then
      for _, row in ipairs(mana_rows) do
        mark(buf, row, mana)
      end
    end
    for _, row in ipairs(card_rows) do
      mark(buf, row, cards)
    end
  end

  if #rows == 0 or waiting then
    return draw()
  end
  local queued = false
  for i, r in ipairs(rows) do
    count.run(r.query, entries, function(err, result)
      -- Rows are from this version of the buffer, so only draw while it's
      -- current, or marks could point at moved lines.
      if not current() then
        return
      end
      results[i] = { err = err, result = result }
      if result then
        last[r.query] = result.total
      end
      -- Each count shows as soon as it's back; ones answered together
      -- (from the card data, or the cache) draw once.
      if not queued then
        queued = true
        vim.schedule(function()
          queued = false
          if current() then
            draw()
          end
        end)
      end
    end, { wanted = current })
  end
end

local decor = attach.new(M.ns, {
  edit_delay = function()
    return M.DEBOUNCE_MS
  end,
  render = render,
})

--- Recount every count line in `buf` now.
---@param buf integer
function M.refresh(buf)
  decor.render(buf)
end

M.attach = decor.attach

function M.detach(buf)
  shown[buf] = nil
  return decor.detach(buf)
end

M.is_attached = decor.is_attached

return M
