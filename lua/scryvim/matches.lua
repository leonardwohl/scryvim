--- The deck cards behind a count line, and the lines they are on: what
--- go-to-definition and references jump to from a count line, and what the
--- count popup lists. From a card line, references go the other way: to the
--- count lines that count it.
local count = require('scryvim.count')
local data = require('scryvim.data')
local parse = require('scryvim.parse')

local M = {}

---@class scryvim.Match
---@field name string the card's full name
---@field row integer 1-based line of the card
---@field count integer the line's quantity
---@field name_range integer[] 0-based, end-exclusive byte range of the name
---@field card table|nil the card, nil when the card data doesn't know it

-- The card lines of `matched` entries, in buffer order.
local function card_lines(lines, matched)
  local out = {}
  for _, e in ipairs(matched) do
    for _, row in ipairs(e.rows or {}) do
      local p = parse.parse(lines[row])
      out[#out + 1] = {
        name = e.name,
        row = row,
        count = p.count,
        name_range = p.name_range,
        card = data.get(e.name),
      }
    end
  end
  table.sort(out, function(a, b)
    return a.row < b.row
  end)
  return out
end

--- True for the count lines that list cards: `// <label> (<query>)` and
--- `// count cards`.
---@param parsed table from `parse.parse`
---@return boolean
function M.is_count(parsed)
  return parsed.kind == 'comment' and (parsed.count == 'query' or parsed.count == 'cards')
end

--- The card lines that the count line `row` (1-based) of `lines` counts, in
--- buffer order: `cb(nil, matches, info)`, with `info.total` the count and
--- `info.query` and `info.label` from the line. `cb(nil, nil)` when `row`
--- isn't such a count line, and `cb(err)` when the count fails. Runs `cb`
--- later when the count needs Scryfall.
---@param lines string[]
---@param row integer
---@param cb fun(err: string|nil, matches: scryvim.Match[]|nil, info: { total: integer, query: string|nil, label: string|nil }|nil)
function M.find(lines, row, cb)
  local p = parse.parse(lines[row] or '')
  if not M.is_count(p) then
    return cb(nil, nil)
  end
  data.ensure()
  if not data.ready() then
    return cb('card data is not loaded yet')
  end
  local entries = count.entries(lines, data.get)
  if p.count == 'cards' then
    local total = 0
    for _, e in ipairs(entries) do
      total = total + e.count
    end
    return cb(nil, card_lines(lines, entries), { total = total })
  end
  count.run(p.query, entries, function(err, result)
    if err then
      return cb(err)
    end
    cb(nil, card_lines(lines, result.matches), { total = result.total, query = p.query, label = p.label })
  end)
end

--- The count lines (1-based) of `lines` that count the card on line `row`,
--- in buffer order: `cb(rows)`. `cb(nil)` when `row` isn't a card line. A
--- count line whose count fails is left out.
---@param lines string[]
---@param row integer
---@param cb fun(rows: integer[]|nil)
function M.counting(lines, row, cb)
  local p = parse.parse(lines[row] or '')
  if p.kind ~= 'card' then
    return cb(nil)
  end
  data.ensure()
  if not data.ready() then
    return cb({})
  end
  local entries = count.entries(lines, data.get)
  -- The card's entry, if this line is one that counts (not the sideboard).
  local entry
  for _, e in ipairs(entries) do
    if vim.tbl_contains(e.rows, row) then
      entry = e
      break
    end
  end
  if not entry then
    return cb({})
  end
  local found, queries = {}, {}
  for i, line in ipairs(lines) do
    local q = parse.parse(line)
    if q.kind == 'comment' and q.count == 'cards' then
      found[#found + 1] = i
    elseif q.kind == 'comment' and q.count == 'query' then
      queries[#queries + 1] = { row = i, query = q.query }
    end
  end
  local function finish()
    table.sort(found)
    cb(found)
  end
  local pending = #queries
  if pending == 0 then
    return finish()
  end
  for _, q in ipairs(queries) do
    count.run(q.query, entries, function(err, result)
      if not err and vim.tbl_contains(result.matches, entry) then
        found[#found + 1] = q.row
      end
      pending = pending - 1
      if pending == 0 then
        finish()
      end
    end)
  end
end

--- Popup title for a count line: ` 24 lands · t:land `.
local function title(info)
  local total = info.total
  local text = ('%d %s'):format(total, info.label or (total == 1 and 'card' or 'cards'))
  return ' ' .. text .. (info.query and (' · ' .. info.query) or '') .. ' '
end

--- Jump the current window to `m`'s line in `bufnr`, through the jumplist.
---@param bufnr integer
---@param m scryvim.Match
function M.jump(bufnr, m)
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  if vim.api.nvim_get_current_buf() ~= bufnr then
    vim.api.nvim_set_current_buf(bufnr)
  end
  vim.cmd("normal! m'")
  local row = math.min(m.row, vim.api.nvim_buf_line_count(bufnr))
  vim.api.nvim_win_set_cursor(0, { row, m.name_range[1] })
  vim.cmd('normal! zv')
end

--- Open the popup over the cards counted by the count line `row` (1-based)
--- of `bufnr`: each card line with a preview of its card, <CR> to jump to
--- the line.
---@param bufnr integer
---@param row integer
function M.popup(bufnr, row)
  local config = require('scryvim.config')
  local picker = require('scryvim.picker')
  local render = require('scryvim.render')
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local win = vim.api.nvim_get_current_win()
  local tick = vim.api.nvim_buf_get_changedtick(bufnr)
  M.find(lines, row, function(err, found, info)
    if err then
      return vim.notify('scryvim: ' .. err, vim.log.levels.ERROR)
    elseif not found then
      return vim.notify('scryvim: not on a count line', vim.log.levels.WARN)
    elseif #found == 0 then
      return vim.notify('scryvim: no deck cards match ' .. (info.query or ''), vim.log.levels.INFO)
    end
    -- Opened only where it was asked for, and never over stale lines.
    if
      vim.api.nvim_get_current_win() ~= win
      or not vim.api.nvim_buf_is_valid(bufnr)
      or vim.api.nvim_buf_get_changedtick(bufnr) ~= tick
    then
      return
    end
    local function quantity(m)
      return m.count
    end
    require('scryvim.picker.buffer').pick(found, {
      title = title(info),
      hint = ' <CR> jump · q close ',
      single = true,
      color = config.get().colors,
      in_deck = quantity,
      format_item = function(m)
        return picker.format_item(m.card or { name = m.name }, function()
          return m.count
        end)
      end,
      preview = function(m)
        return m.card and render.markdown(m.card) or ('*Unknown card: %s*'):format(m.name)
      end,
      on_choose = function(chosen)
        if chosen[1] then
          M.jump(bufnr, chosen[1])
        end
      end,
    })
  end)
end

-- What the normal-mode mapping `map` (from `maparg()`) does, as a function.
local function run_map(map)
  return function()
    local keys
    if map.callback then
      keys = map.callback()
      if not map.expr or map.expr == 0 then
        return
      end
    elseif map.expr == 1 then
      keys = vim.api.nvim_eval(map.rhs)
    else
      keys = vim.keycode(map.rhs)
    end
    if type(keys) == 'string' and keys ~= '' then
      if map.replace_keycodes == 1 then
        keys = vim.keycode(keys)
      end
      vim.api.nvim_feedkeys(keys, map.noremap == 1 and 'n' or 'm', false)
    end
  end
end

--- In deck buffer `bufnr`, make the `count_keys` that are mapped (usually
--- to an LSP picker: go to definition, references) open the count popup on
--- a count line, so the cards show with their previews. Elsewhere the keys
--- do what they did. Safe to call again.
---@param bufnr integer
function M.wrap_keys(bufnr)
  local keys = require('scryvim.config').get().count_keys
  if not keys or not vim.api.nvim_buf_is_valid(bufnr) then
    return
  end
  vim.api.nvim_buf_call(bufnr, function()
    for _, lhs in ipairs(keys) do
      local map = vim.fn.maparg(lhs, 'n', false, true)
      if next(map) and not (map.buffer == 1 and map.desc and map.desc:find('%(scryvim count popup%)$')) then
        local fallback = run_map(map)
        vim.keymap.set('n', lhs, function()
          local row = vim.api.nvim_win_get_cursor(0)[1]
          local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ''
          if M.is_count(parse.parse(line)) then
            return M.popup(vim.api.nvim_get_current_buf(), row)
          end
          fallback()
        end, {
          buffer = bufnr,
          nowait = map.nowait == 1,
          silent = map.silent == 1,
          desc = (map.desc and map.desc ~= '' and map.desc .. ' ' or '') .. '(scryvim count popup)',
        })
      end
    end
  end)
end

return M
