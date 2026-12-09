-- The built-in results popup (picker = 'buffer').
local results = require('scryvim.picker.buffer')

local ITEMS = {
  { name = 'Lightning Bolt', mana_cost = '{R}', type_line = 'Instant' },
  { name = 'Counterspell', mana_cost = '{U}{U}', type_line = 'Instant' },
  { name = 'Llanowar Elves', mana_cost = '{G}', type_line = 'Creature — Elf Druid' },
}

local function names(cards)
  return vim.tbl_map(function(c)
    return c.name
  end, cards or {})
end

local function open(result)
  return results.pick(ITEMS, {
    prompt = 'Scryfall: test',
    color = true,
    format_item = function(card)
      return card.name .. ' ' .. card.mana_cost
    end,
    preview = function(card)
      return '**' .. card.name .. '**  ' .. card.mana_cost
    end,
    on_choose = function(cards)
      result.chosen = cards
    end,
  })
end

local function feed(keys)
  vim.api.nvim_feedkeys(vim.keycode(keys), 'mx', false)
  -- Headless Neovim only fires CursorMoved on redraw.
  vim.api.nvim_exec_autocmds('CursorMoved', { buffer = vim.api.nvim_get_current_buf() })
end

local function preview_text(ui)
  return table.concat(vim.api.nvim_buf_get_lines(ui.preview_buf, 0, -1, false), '\n')
end

local function floats()
  local n = 0
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_config(win).relative ~= '' then
      n = n + 1
    end
  end
  return n
end

describe('results popup', function()
  local origin

  before_each(function()
    vim.o.columns, vim.o.lines = 200, 50
    -- Earlier specs can leave insert mode pending (telescope's prompt).
    vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false)
    vim.cmd('silent! only! | enew!')
    origin = vim.api.nvim_get_current_win()
  end)

  after_each(function()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_config(win).relative ~= '' then
        pcall(vim.api.nvim_win_close, win, true)
      end
    end
  end)

  it('lists every card in a focused normal-mode buffer with a preview', function()
    local ui = open({})
    assert.are.equal(ui.list_win, vim.api.nvim_get_current_win())
    assert.are.equal('n', vim.api.nvim_get_mode().mode)
    assert.are.same(
      { 'Lightning Bolt {R}', 'Counterspell {U}{U}', 'Llanowar Elves {G}' },
      vim.api.nvim_buf_get_lines(ui.list_buf, 0, -1, false)
    )
    assert.is_false(vim.bo[ui.list_buf].modifiable)
    assert.are.equal('**Lightning Bolt**  {R}', preview_text(ui))
    local marks = vim.api.nvim_buf_get_extmarks(ui.list_buf, -1, 0, -1, { details = true })
    assert.is_true(#marks >= 3, 'mana symbols are colored')
  end)

  it('follows the cursor with j and / search', function()
    local ui = open({})
    feed('j')
    assert.are.equal('**Counterspell**  {U}{U}', preview_text(ui))
    feed('/Elves<CR>')
    assert.are.equal(3, vim.api.nvim_win_get_cursor(ui.list_win)[1])
    assert.are.equal('**Llanowar Elves**  {G}', preview_text(ui))
  end)

  it('adds the card under the cursor on <CR> and returns to the deck', function()
    local result = {}
    open(result)
    feed('j<CR>')
    assert.are.same({ 'Counterspell' }, names(result.chosen))
    assert.are.equal(0, floats())
    assert.are.equal(origin, vim.api.nvim_get_current_win())
  end)

  it('adds marked cards in list order', function()
    local result = {}
    open(result)
    feed('G<Tab>gg<Tab><CR>')
    assert.are.same({ 'Lightning Bolt', 'Llanowar Elves' }, names(result.chosen))
  end)

  it('unmarks on a second <Tab> and counts marks in the footer', function()
    local result = {}
    local ui = open(result)
    feed('<Tab><Tab>')
    local footer = vim.api.nvim_win_get_config(ui.list_win).footer
    assert.truthy(vim.inspect(footer):find('2 marked', 1, true))
    feed('k<Tab>')
    footer = vim.api.nvim_win_get_config(ui.list_win).footer
    assert.truthy(vim.inspect(footer):find('1 marked', 1, true))
    feed('<CR>')
    assert.are.same({ 'Lightning Bolt' }, names(result.chosen))
  end)

  it('marks and adds visual selections', function()
    local result = {}
    open(result)
    feed('jVj<CR>')
    assert.are.same({ 'Counterspell', 'Llanowar Elves' }, names(result.chosen))

    result = {}
    open(result)
    feed('Vj<Tab>G<CR>')
    assert.are.same({ 'Lightning Bolt', 'Counterspell' }, names(result.chosen))
  end)

  it('closes without choosing on q, and when the popup is left', function()
    local result = {}
    open(result)
    feed('q')
    assert.is_nil(result.chosen)
    assert.are.equal(0, floats())

    open(result)
    vim.api.nvim_set_current_win(origin)
    vim.wait(100, function()
      return floats() == 0
    end)
    assert.are.equal(0, floats())
    assert.is_nil(result.chosen)
  end)

  it('appends later pages, keeping marks and the cursor', function()
    local result = {}
    local ui = results.pick({ ITEMS[1] }, {
      prompt = 'Scryfall: test',
      color = true,
      loading = true,
      format_item = function(card)
        return card.name .. ' ' .. card.mana_cost
      end,
      preview = function(card)
        return card.name
      end,
      on_choose = function(cards)
        result.chosen = cards
      end,
    })
    assert.truthy(vim.inspect(vim.api.nvim_win_get_config(ui.list_win).title):find('(1…)', 1, true))
    feed('<Tab>')
    ui.append({ ITEMS[2], ITEMS[3] }, false)
    assert.are.equal(3, vim.api.nvim_buf_line_count(ui.list_buf))
    assert.truthy(vim.inspect(vim.api.nvim_win_get_config(ui.list_win).title):find('(3)', 1, true))
    local hl = vim.api.nvim_buf_get_extmarks(ui.list_buf, require('scryvim.colors').ns, { 2, 0 }, { 2, -1 }, {})
    assert.are.equal(1, #hl)
    feed('G<Tab><CR>')
    assert.are.same({ 'Lightning Bolt', 'Llanowar Elves' }, names(result.chosen))
    -- Pages that arrive after the popup closed are dropped.
    ui.append({ ITEMS[1] }, false)
  end)

  it('highlights the deck count of cards already in the deck', function()
    local function in_deck(card)
      return card.name == 'Counterspell' and 2 or 0
    end
    local ui = results.pick({ ITEMS[1] }, {
      prompt = 'Scryfall: test',
      in_deck = in_deck,
      format_item = function(card)
        local n = in_deck(card)
        return ('%3s %s'):format(n > 0 and n .. 'x' or '', card.name)
      end,
      preview = function(card)
        return card.name
      end,
      on_choose = function() end,
    })
    ui.append({ ITEMS[2], ITEMS[3] }, false)
    local ns = vim.api.nvim_get_namespaces()['scryvim.results']
    local marks = vim.api.nvim_buf_get_extmarks(ui.list_buf, ns, 0, -1, { details = true })
    assert.are.equal(1, #marks)
    assert.are.equal(1, marks[1][2])
    assert.are.equal(1, marks[1][3])
    assert.are.equal(3, marks[1][4].end_col)
    assert.are.equal('ScryvimInDeck', marks[1][4].hl_group)
  end)

  it('stacks the preview below the list on narrow screens', function()
    vim.o.columns = 100
    local list, preview = results.layout()
    assert.are.equal(list.col, preview.col)
    assert.is_true(preview.row > list.row + list.height)
    vim.o.columns = 200
    list, preview = results.layout()
    assert.are.equal(list.row, preview.row)
    assert.is_true(preview.col > list.col + list.width)
  end)

  it('gives a stacked preview the room, keeping a few results', function()
    vim.o.columns, vim.o.lines = 100, 40
    local list, preview = results.layout()
    assert.are.equal(results.LIST_ROWS, list.height)
    assert.are.equal(list.row + list.height + 2, preview.row)
    local inner = list.height + preview.height
    assert.is_true(preview.height > list.height)
    -- A card that fits leaves the list alone.
    list = results.layout(preview.height)
    assert.are.equal(results.LIST_ROWS, list.height)
    -- A longer one takes rows from the list, down to MIN_LIST_ROWS.
    list, preview = results.layout(preview.height + 2)
    assert.are.equal(results.LIST_ROWS - 2, list.height)
    assert.are.equal(inner, list.height + preview.height)
    list, preview = results.layout(100)
    assert.are.equal(results.MIN_LIST_ROWS, list.height)
    assert.are.equal(inner, list.height + preview.height)
  end)

  it('grows the stacked preview to fit a long card', function()
    vim.o.columns, vim.o.lines = 100, 40
    local long = {}
    for i = 1, 22 do
      long[i] = 'line ' .. i
    end
    local ui = results.pick(ITEMS, {
      prompt = 'Scryfall: test',
      format_item = function(card)
        return card.name
      end,
      preview = function(card)
        return card.name == 'Counterspell' and table.concat(long, '\n') or card.name
      end,
      on_choose = function() end,
    })
    assert.are.equal(results.LIST_ROWS, vim.api.nvim_win_get_height(ui.list_win))
    feed('j')
    assert.are.equal(22, vim.api.nvim_win_get_height(ui.preview_win))
    assert.are.equal(5, vim.api.nvim_win_get_height(ui.list_win))
    feed('j')
    assert.are.equal(results.LIST_ROWS, vim.api.nvim_win_get_height(ui.list_win))
    feed('q')
  end)

  it('keeps smooth-scroll plugins from animating the list', function()
    -- Resizing for a long card scrolls the list; an animated scroll would
    -- carry the cursor back to the previous card.
    local ui = open({})
    assert.is_false(vim.b[ui.list_buf].snacks_scroll)
    assert.is_true(vim.b[ui.list_buf].minianimate_disable)
    feed('q')
  end)

  it('ignores the card length side by side', function()
    vim.o.columns, vim.o.lines = 200, 40
    local list, preview = results.layout()
    local list2, preview2 = results.layout(100)
    assert.are.same(list, list2)
    assert.are.same(preview, preview2)
  end)
  describe('with card images', function()
    local image = require('scryvim.image')
    local enabled, on_ready = image.enabled, image.on_ready
    local ready, subscribers

    before_each(function()
      -- Let closes that earlier popups scheduled run first: one moves to
      -- its origin window, which would close this popup too.
      vim.wait(20)
      ready, subscribers = {}, {}
      image.enabled = function()
        return true
      end
      image.on_ready = function(fn)
        subscribers[#subscribers + 1] = fn
        return function()
          subscribers[#subscribers] = nil
        end
      end
    end)

    after_each(function()
      image.enabled, image.on_ready = enabled, on_ready
    end)

    local function open_with_images(sizes)
      return results.pick(ITEMS, {
        prompt = 'Scryfall: test',
        format_item = function(card)
          return card.name
        end,
        preview = function(card)
          return 'text of ' .. card.name
        end,
        image = function(card, size, owner)
          sizes[#sizes + 1] = { size = size, owner = owner }
          if ready[card.name] then
            return { 'image of ' .. card.name, '', 'bans' }, { { 0, 0, 3, 'Normal' } }
          end
        end,
        on_choose = function() end,
      })
    end

    it('shows the image of the card under the cursor, once it arrives', function()
      local sizes = {}
      ready['Counterspell'] = true
      local ui = open_with_images(sizes)
      assert.are.equal('text of Lightning Bolt', preview_text(ui))
      local _, pc = results.layout()
      assert.are.same({ width = pc.width - 1, height = pc.height - results.IMAGE_TEXT_ROWS, max = 1 }, sizes[1].size)
      feed('j')
      assert.are.equal('image of Counterspell\n\nbans', preview_text(ui))
      assert.are.equal(1, #vim.api.nvim_buf_get_extmarks(ui.preview_buf, image.ns, 0, -1, {}))
      feed('k')
      assert.are.equal(0, #vim.api.nvim_buf_get_extmarks(ui.preview_buf, image.ns, 0, -1, {}))
      ready['Lightning Bolt'] = true
      assert.are.equal(1, #subscribers)
      subscribers[1]()
      assert(vim.wait(1000, function()
        return preview_text(ui) == 'image of Lightning Bolt\n\nbans'
      end))
      vim.api.nvim_win_close(ui.list_win, true)
      assert(vim.wait(1000, function()
        return #subscribers == 0
      end))
    end)

    it('shows text when images are off', function()
      image.enabled = function()
        return false
      end
      ready['Lightning Bolt'] = true
      local sizes = {}
      local ui = open_with_images(sizes)
      assert.are.equal('text of Lightning Bolt', preview_text(ui))
      assert.are.equal(0, #sizes)
    end)
  end)
end)
