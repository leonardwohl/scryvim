-- From count lines to the cards they count: matches.find/counting and the
-- :Scryvim matches popup. The LSP requests are in lsp_spec.
local helpers = require('helpers')
local count = require('scryvim.count')
local http = require('scryvim.http')
local matches = require('scryvim.matches')

local LINES = {
  'Deck', -- 1
  '// Instants (t:instant)', -- 2
  '// count cards', -- 3
  '4 Lightning Bolt', -- 4
  '2 Counterspell', -- 5
  '3 Island', -- 6
  '1 Wrath of God', -- 7
  '  1x lightning bolt', -- 8
  '// just a comment', -- 9
  '// count mana symbols', -- 10
  '', -- 11
  'Sideboard', -- 12
  '2 Counterspell', -- 13
}

local INSTANTS = { ['Lightning Bolt'] = true, ['Counterspell'] = true }

local orig = http.get_json
local requests = 0

-- Scryfall stand-in for `t:instant`: answers with the instants asked about.
local function serve()
  http.get_json = function(url, cb)
    requests = requests + 1
    local query = vim.uri_decode(url:match('q=(.*)$'))
    local found = {}
    for name in query:gmatch('!"(.-)"') do
      if INSTANTS[name] then
        found[#found + 1] = { name = name }
      end
    end
    vim.schedule(function()
      cb(nil, { object = 'list', data = found })
    end)
  end
end

local function find(lines, row)
  local done, out = false, nil
  matches.find(lines, row, function(...)
    done, out = true, { ... }
  end)
  assert(vim.wait(3000, function()
    return done
  end))
  return unpack(out, 1, 3)
end

local function rows(found)
  return vim.tbl_map(function(m)
    return m.row
  end, found)
end

describe('count matches', function()
  setup(function()
    helpers.block_network()
    helpers.load_fixture()
  end)

  before_each(function()
    count._reset()
    requests = 0
    serve()
  end)

  after_each(function()
    http.get_json = orig
  end)

  it('finds the card lines a count line counts, in buffer order', function()
    local err, found, info = find(LINES, 2)
    assert.is_nil(err)
    -- Both Lightning Bolt lines; not the sideboard Counterspell.
    assert.are.same({ 4, 5, 8 }, rows(found))
    assert.are.same({ total = 7, query = 't:instant', label = 'Instants' }, info)
    assert.are.equal('Lightning Bolt', found[3].name)
    assert.are.equal(1, found[3].count)
    assert.are.same({ 5, 19 }, found[3].name_range)
    assert.are.equal('Instant', found[1].card.type_line)
  end)

  it('lists every main-deck card line for a count cards line, without Scryfall', function()
    local err, found, info = find(LINES, 3)
    assert.is_nil(err)
    assert.are.same({ 4, 5, 6, 7, 8 }, rows(found))
    assert.are.equal(11, info.total)
    assert.are.equal(0, requests)
  end)

  it('passes on other lines', function()
    for _, row in ipairs({ 1, 4, 9, 10, 11 }) do
      local err, found = find(LINES, row)
      assert.is_nil(err, row)
      assert.is_nil(found, row)
    end
  end)

  it('reports a failed count', function()
    http.get_json = function(_, cb)
      vim.schedule(function()
        cb('HTTP 503')
      end)
    end
    local err, found = find(LINES, 2)
    assert.are.equal('HTTP 503', err)
    assert.is_nil(found)
  end)

  it('finds the count lines that count a card line', function()
    local function counting(row)
      local done, out = false, nil
      matches.counting(LINES, row, function(r)
        done, out = true, r
      end)
      assert(vim.wait(3000, function()
        return done
      end))
      return out
    end
    assert.are.same({ 2, 3 }, counting(4))
    assert.are.same({ 2, 3 }, counting(8))
    assert.are.same({ 3 }, counting(6))
    -- The sideboard isn't counted.
    assert.are.same({}, counting(13))
    assert.is_nil(counting(2))
  end)
end)

describe(':Scryvim matches popup', function()
  local deck, origin

  local function feed(keys)
    vim.api.nvim_feedkeys(vim.keycode(keys), 'mx', false)
    vim.api.nvim_exec_autocmds('CursorMoved', { buffer = vim.api.nvim_get_current_buf() })
  end

  local function wait_popup()
    assert(vim.wait(3000, function()
      return vim.api.nvim_get_current_win() ~= origin
    end))
    return vim.api.nvim_get_current_win()
  end

  setup(function()
    helpers.block_network()
    helpers.load_fixture()
  end)

  before_each(function()
    vim.o.columns, vim.o.lines = 200, 50
    vim.cmd('silent! only! | enew!')
    count._reset()
    serve()
    deck = vim.api.nvim_get_current_buf()
    vim.api.nvim_buf_set_lines(deck, 0, -1, false, LINES)
    origin = vim.api.nvim_get_current_win()
  end)

  after_each(function()
    http.get_json = orig
    vim.cmd('silent! only!')
  end)

  it('lists the counted cards with a preview, and jumps to one on <CR>', function()
    vim.api.nvim_win_set_cursor(0, { 2, 0 })
    require('scryvim').matches()
    local win = wait_popup()
    local list = vim.api.nvim_win_get_buf(win)
    local items = vim.api.nvim_buf_get_lines(list, 0, -1, false)
    assert.are.equal(3, #items)
    assert.truthy(items[1]:find('^ 4x Lightning Bolt'))
    assert.truthy(items[2]:find('^ 2x Counterspell'))
    assert.truthy(items[3]:find('^ 1x Lightning Bolt'))
    assert.are.equal(' 7 Instants · t:instant ', vim.api.nvim_win_get_config(win).title[1][1])

    feed('j')
    local preview
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      if w ~= win and vim.api.nvim_win_get_config(w).relative ~= '' then
        preview = vim.api.nvim_win_get_buf(w)
      end
    end
    assert.truthy(table.concat(vim.api.nvim_buf_get_lines(preview, 0, -1, false), '\n'):find('Counterspell'))
    -- No marking in this popup.
    assert.are.same({}, vim.fn.maparg('<Tab>', 'n', false, true))

    feed('j<CR>')
    assert.are.equal(origin, vim.api.nvim_get_current_win())
    assert.are.same({ 8, 5 }, vim.api.nvim_win_get_cursor(0))
    -- Back to the count line through the jumplist.
    feed('<C-o>')
    assert.are.equal(2, vim.api.nvim_win_get_cursor(0)[1])
  end)

  it('warns off a count line', function()
    local notified
    local notify = vim.notify
    vim.notify = function(msg)
      notified = msg
    end
    vim.api.nvim_win_set_cursor(0, { 4, 0 })
    require('scryvim').matches()
    vim.notify = notify
    assert.are.equal('scryvim: not on a count line', notified)
    assert.are.equal(origin, vim.api.nvim_get_current_win())
  end)

  describe('from LSP keys', function()
    after_each(function()
      pcall(vim.keymap.del, 'n', 'gd', { buffer = deck })
      pcall(vim.keymap.del, 'n', 'gr', { buffer = deck })
      pcall(vim.keymap.del, 'n', 'gI')
      vim.g.scryvim_test_jumped = nil
    end)

    it('opens the popup on a count line, and does what the key did elsewhere', function()
      local picked = 0
      vim.keymap.set('n', 'gd', function()
        picked = picked + 1
      end, { buffer = deck, desc = 'Goto Definition' })
      vim.keymap.set('n', 'gI', ':let g:scryvim_test_jumped = 1<CR>', { silent = true })
      matches.wrap_keys(deck)
      -- Again, as on a second LspAttach: still one wrap.
      matches.wrap_keys(deck)
      assert.are.equal('Goto Definition (scryvim count popup)', vim.fn.maparg('gd', 'n', false, true).desc)
      -- Not mapped before, so left alone.
      assert.are.same({}, vim.fn.maparg('gr', 'n', false, true))

      vim.api.nvim_win_set_cursor(0, { 4, 0 })
      feed('gd')
      assert.are.equal(1, picked)
      feed('gI')
      assert.are.equal(1, vim.g.scryvim_test_jumped)
      assert.are.equal(origin, vim.api.nvim_get_current_win())

      vim.api.nvim_win_set_cursor(0, { 2, 0 })
      feed('gd')
      local win = wait_popup()
      assert.are.equal(1, picked)
      assert.are.equal(3, #vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false))
      feed('q')
      assert.are.equal(origin, vim.api.nvim_get_current_win())
    end)

    it('leaves the keys alone with count_keys = false', function()
      local g = vim.g.scryvim
      vim.g.scryvim = vim.tbl_extend('force', g, { count_keys = false })
      vim.keymap.set('n', 'gd', '<Nop>', { buffer = deck, desc = 'mine' })
      matches.wrap_keys(deck)
      vim.g.scryvim = g
      assert.are.equal('mine', vim.fn.maparg('gd', 'n', false, true).desc)
    end)
  end)
end)
