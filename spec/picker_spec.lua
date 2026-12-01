local helpers = require('helpers')
local picker = require('scryvim.picker')

local function card(name)
  return { name = name, mana_cost = '{R}', type_line = 'Instant' }
end

local function buffer(lines, row)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_set_current_buf(buf)
  vim.api.nvim_win_set_cursor(0, { row or 1, 0 })
  return buf
end

describe('picker', function()
  before_each(function()
    helpers.block_network()
    picker._clear_cache()
  end)

  it('increments existing lines, keeping their style', function()
    local buf = buffer({ 'Bolt', '4 Shock', '4x Duress', 'SB: Island' })
    picker.insert(buf, 1, { card('Bolt'), card('Shock'), card('Duress'), card('Island') })
    assert.are.same({ '2 Bolt', '5 Shock', '5x Duress', 'SB: 2 Island' }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
  end)

  it('inserts new cards on consecutive lines below the cursor', function()
    local buf = buffer({ 'Deck', '1 Opt', '', 'Sideboard' }, 2)
    picker.insert(buf, 2, { card('Bolt'), card('Shock') })
    assert.are.same(
      { 'Deck', '1 Opt', '1 Bolt', '1 Shock', '', 'Sideboard' },
      vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    )
  end)

  it('applies many picks as one change and one undo step', function()
    local buf = buffer({ 'Deck', '4 Opt', '', 'Sideboard', '1 Duress' }, 2)
    -- Setting 'undolevels' closes the undo block of the setup lines.
    vim.bo[buf].undolevels = vim.bo[buf].undolevels
    local changes = 0
    vim.api.nvim_buf_attach(buf, false, {
      on_lines = function()
        changes = changes + 1
      end,
    })
    local cards = { card('Opt'), card('Duress') }
    for i = 1, 20 do
      cards[#cards + 1] = card('Card ' .. i)
    end
    picker.insert(buf, 2, cards)
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    assert.are.equal(1, changes)
    assert.are.equal('5 Opt', lines[2])
    assert.are.equal('1 Card 1', lines[3])
    assert.are.equal('1 Card 20', lines[22])
    assert.are.same({ '', 'Sideboard', '2 Duress' }, vim.list_slice(lines, 23))
    vim.cmd('undo')
    assert.are.same({ 'Deck', '4 Opt', '', 'Sideboard', '1 Duress' }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
  end)

  it('matches multi-face cards by front face', function()
    local buf = buffer({ '1 Delver of Secrets' })
    picker.insert(buf, 1, {
      { name = 'Delver of Secrets // Insectile Aberration', card_faces = { { name = 'Delver of Secrets' } } },
    })
    assert.are.same({ '2 Delver of Secrets' }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
  end)

  it('counts the deck, matching multi-face cards by either name', function()
    local buf = buffer({
      'Deck',
      '2 Lightning Bolt',
      '1x Delver of Secrets',
      '',
      'Sideboard',
      'SB: 1 lightning bolt (2X2) 117',
      '1 Fire // Ice',
    })
    local counts = picker.deck_counts(buf)
    assert.are.equal(3, picker.in_deck(counts, card('Lightning Bolt')))
    assert.are.equal(0, picker.in_deck(counts, card('Shock')))
    local delver = {
      name = 'Delver of Secrets // Insectile Aberration',
      card_faces = { { name = 'Delver of Secrets' }, { name = 'Insectile Aberration' } },
    }
    assert.are.equal(1, picker.in_deck(counts, delver))
    local fire = { name = 'Fire // Ice', card_faces = { { name = 'Fire' }, { name = 'Ice' } } }
    assert.are.equal(1, picker.in_deck(counts, fire))
  end)

  it('starts result lines with the deck count when the deck has cards', function()
    local plain = picker.format_item(card('Shock'))
    local function in_deck(c)
      return c.name == 'Lightning Bolt' and 4 or 0
    end
    local bolt = picker.format_item(card('Lightning Bolt'))
    assert.are.equal(' 4x ' .. bolt, picker.format_item(card('Lightning Bolt'), in_deck))
    assert.are.equal('    ' .. plain, picker.format_item(card('Shock'), in_deck))

    local orig = picker.fetch
    picker.fetch = function(_, _, cb)
      cb(nil, { card('Lightning Bolt'), card('Shock') })
    end
    local lines = {}
    vim.g.scryvim = {
      picker = {
        pick = function(items, opts)
          for i, c in ipairs(items) do
            lines[i] = opts.format_item(c)
          end
        end,
      },
    }
    local notify = vim.notify
    vim.notify = function() end
    buffer({ '// Burn', '2 Lightning Bolt' })
    picker.search('t:instant')
    assert.are.same({ ' 2x ' .. bolt, '    ' .. plain }, lines)
    buffer({ '// nothing yet' })
    picker.search('t:instant')
    assert.are.same({ bolt, plain }, lines)
    vim.notify = notify
    picker.fetch = orig
    vim.g.scryvim = nil
  end)

  it('runs search -> adapter -> insert', function()
    local http = require('scryvim.http')
    local urls = {}
    local orig = http.get_json
    http.get_json = function(url, cb)
      urls[#urls + 1] = url
      if #urls == 1 then
        cb(nil, {
          data = { { name = 'Bolt', prices = {} } },
          total_cards = 1000,
          has_more = true,
          next_page = 'https://api.scryfall.com/cards/search?page=2&q=x',
        })
      else
        cb(nil, { data = { { name = 'Shock' } }, has_more = true, next_page = 'never' })
      end
    end
    local seen
    vim.g.scryvim = {
      search = { max_pages = 3 },
      picker = {
        pick = function(items, opts)
          seen = items
          assert.are.equal('string', type(opts.format_item(items[1])))
          assert.are.equal('string', type(opts.preview(items[1])))
          opts.on_choose({ items[2] })
        end,
      },
    }
    local buf = buffer({ '1 Opt' })
    local notify = vim.notify
    vim.notify = function() end
    picker.search('t:instant c:r')
    vim.notify = notify
    http.get_json = orig
    vim.g.scryvim = nil

    assert.are.same({
      'https://api.scryfall.com/cards/search?q=t%3Ainstant%20c%3Ar',
      'https://api.scryfall.com/cards/search?page=2&q=x',
      'https://api.scryfall.com/cards/search?page=3&q=x',
    }, urls)
    assert.are.same({ { name = 'Bolt' }, { name = 'Shock' }, { name = 'Shock' } }, seen)
    assert.are.same({ '1 Opt', '1 Shock' }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
  end)

  it('opens a streaming adapter on the first page and appends the rest', function()
    local orig = picker.fetch
    local finish
    picker.fetch = function(_, _, cb, on_page)
      on_page({ card('Bolt') }, { page = 1, last = false, total_cards = 3 })
      on_page({ card('Shock'), card('Opt') }, { page = 2, last = true, total_cards = 3 })
      finish = cb
    end
    local events = {}
    vim.g.scryvim = {
      picker = {
        streams = true,
        pick = function(items, opts)
          events[#events + 1] = { 'pick', #items, opts.loading }
          return {
            append = function(cards, loading)
              events[#events + 1] = { 'append', #cards, loading }
            end,
          }
        end,
      },
    }
    local notify = vim.notify
    vim.notify = function() end
    picker.search('t:instant')
    finish(nil, { card('Bolt'), card('Shock'), card('Opt') })
    vim.notify = notify
    picker.fetch = orig
    vim.g.scryvim = nil
    assert.are.same({ { 'pick', 1, true }, { 'append', 2, false }, { 'append', 0, false } }, events)
  end)

  describe('fetch', function()
    local http = require('scryvim.http')
    local orig = http.get_json
    local urls, replies

    -- Page 1 answers at once; later pages wait until `reply(n)`.
    local function serve(total, fail)
      urls, replies = {}, {}
      http.get_json = function(url, cb)
        urls[#urls + 1] = url
        local n = tonumber(url:match('[?&]page=(%d+)')) or 1
        local obj = {
          data = { { name = 'Card ' .. n, prices = {} } },
          total_cards = total,
          has_more = total > picker.PAGE_SIZE,
          next_page = 'https://api.scryfall.com/cards/search?page=2&q=x',
        }
        if n == 1 then
          cb(nil, obj)
        else
          replies[n] = function()
            if fail == n then
              cb('boom')
            else
              cb(nil, obj)
            end
          end
        end
      end
    end

    local function reply(n)
      replies[n]()
    end

    after_each(function()
      http.get_json = orig
    end)

    it('hands over pages in order as they arrive', function()
      serve(1000)
      local seen, done = {}, nil
      picker.fetch('t:land', 3, function(err, cards)
        done = { err = err, cards = cards }
      end, function(cards, info)
        seen[#seen + 1] = { cards[1].name, info.page, info.last, info.total_cards }
      end)
      assert.are.same({ { 'Card 1', 1, false, 1000 } }, seen)
      reply(3)
      assert.are.equal(1, #seen)
      reply(2)
      assert.are.same({ 'Card 2', 2, false, 1000 }, seen[2])
      assert.are.same({ 'Card 3', 3, true, 1000 }, seen[3])
      assert.is_nil(done.err)
      assert.are.same({ { name = 'Card 1' }, { name = 'Card 2' }, { name = 'Card 3' } }, done.cards)
    end)

    it('marks a single page as the last', function()
      serve(10)
      local info
      picker.fetch('ashling', 3, function() end, function(_, i)
        info = i
      end)
      assert.are.same({ page = 1, last = true, total_cards = 10 }, info)
      assert.are.equal(1, #urls)
    end)

    it('serves a repeated search from the cache', function()
      serve(1000)
      picker.fetch('t:land', 3, function() end)
      reply(2)
      reply(3)
      assert.are.equal(3, #urls)
      local cards, pages = nil, {}
      picker.fetch('t:land', 3, function(err, c)
        assert.is_nil(err)
        cards = c
      end, function(c, info)
        pages[#pages + 1] = { #c, info }
      end)
      assert.are.equal(3, #urls)
      assert.are.equal(3, #cards)
      assert.are.same({ { 3, { page = 1, last = true, total_cards = 1000 } } }, pages)
      -- A different page limit is a different search.
      picker.fetch('t:land', 2, function() end)
      assert.are.equal(5, #urls)
    end)

    it('does not cache a search with a failed page', function()
      serve(1000, 2)
      local seen, err = {}, nil
      picker.fetch('t:land', 3, function(e)
        err = e
      end, function(cards, info)
        seen[#seen + 1] = { #cards, info.page }
      end)
      reply(2)
      reply(3)
      assert.are.equal('boom', err)
      assert.are.same({ { 1, 1 }, { 0, 2 }, { 1, 3 } }, seen)
      picker.fetch('t:land', 3, function() end)
      assert.are.equal(6, #urls)
    end)

    it('expires cached searches', function()
      serve(10)
      picker.fetch('a', 1, function() end)
      local ttl = picker.CACHE_TTL_MS
      picker.CACHE_TTL_MS = -1
      picker.fetch('a', 1, function() end)
      picker.CACHE_TTL_MS = ttl
      assert.are.equal(2, #urls)
    end)
  end)

  it('prefills the prompt with the last search', function()
    local orig_input, orig_fetch = vim.ui.input, picker.fetch
    local defaults = {}
    vim.ui.input = function(opts)
      defaults[#defaults + 1] = opts.default or false
    end
    picker.fetch = function() end
    vim.g.scryvim = { picker = { pick = function() end } }
    buffer({ '' })
    picker.search()
    picker.search('t:instant c:r')
    picker.search()
    vim.g.scryvim = { picker = { pick = function() end }, search = { prefill = false } }
    picker.search()
    vim.ui.input, picker.fetch = orig_input, orig_fetch
    vim.g.scryvim = nil
    assert.are.same({ false, 't:instant c:r', false }, defaults)
  end)

  it('shows a spinner until results arrive, and the wait after a 429', function()
    local progress = require('scryvim.progress')
    local http = require('scryvim.http')
    local orig_echo, orig_fetch, orig_backoff, notify = progress._echo, picker.fetch, http.backoff_ms, vim.notify
    local echoed, done = {}, nil
    progress._echo = function(msg)
      echoed[#echoed + 1] = msg
    end
    picker.fetch = function(_, _, cb)
      done = cb
    end
    vim.notify = function() end
    vim.g.scryvim = { picker = { pick = function() end } }
    buffer({ '' })
    local wait = 0
    http.backoff_ms = function()
      return wait
    end

    picker.search('bolt')
    assert(vim.wait(1000, function()
      return #echoed > 0
    end))
    assert.truthy(echoed[#echoed]:find('searching Scryfall for bolt', 1, true))
    wait = 24500
    local n = #echoed
    assert(vim.wait(1000, function()
      return #echoed > n
    end))
    assert.truthy(echoed[#echoed]:find('rate limit hit, searching for bolt in 25s', 1, true))
    done(nil, { card('Lightning Bolt') })
    assert.is_false(progress.running())
    assert.are.equal('', echoed[#echoed])

    progress._echo, picker.fetch, http.backoff_ms, vim.notify = orig_echo, orig_fetch, orig_backoff, notify
    vim.g.scryvim = nil
  end)

  describe('while a search is in flight', function()
    local orig_input, orig_fetch, notify
    local fetches, input_cb, picks

    before_each(function()
      orig_input, orig_fetch, notify = vim.ui.input, picker.fetch, vim.notify
      fetches, picks = {}, {}
      vim.ui.input = function(opts, cb)
        input_cb = cb
        picks[#picks + 1] = { 'prompt', opts.prompt }
      end
      picker.fetch = function(query, _, cb)
        fetches[query] = cb
      end
      vim.notify = function() end
      vim.g.scryvim = {
        picker = {
          pick = function(items, opts)
            picks[#picks + 1] = { 'pick', opts.prompt, #items }
          end,
        },
      }
      buffer({ '' })
    end)

    after_each(function()
      vim.ui.input, picker.fetch, vim.notify = orig_input, orig_fetch, notify
      vim.g.scryvim = nil
    end)

    it('holds results while the prompt is open and drops them for a new search', function()
      picker.search('bolt')
      picker.search()
      fetches.bolt(nil, { card('Bolt') })
      assert.are.same({ { 'prompt', 'Scryfall search (still searching bolt): ' } }, picks)
      input_cb('shock')
      fetches.shock(nil, { card('Shock') })
      vim.wait(50)
      assert.are.same({ 'pick', 'Scryfall: shock', 1 }, picks[2])
      assert.are.equal(2, #picks)
    end)

    it('shows held results once the prompt is cancelled', function()
      picker.search('bolt')
      picker.search()
      fetches.bolt(nil, { card('Bolt') })
      input_cb(nil)
      assert.are.equal(1, #picks)
      vim.wait(100, function()
        return #picks == 2
      end)
      assert.are.same({ 'pick', 'Scryfall: bolt', 1 }, picks[2])
    end)

    it('drops a slow reply once a newer search started', function()
      picker.search('bolt')
      picker.search('shock')
      fetches.shock(nil, { card('Shock') })
      fetches.bolt(nil, { card('Bolt') })
      assert.are.same({ { 'pick', 'Scryfall: shock', 1 } }, picks)
    end)
  end)

  it('resolves auto in order snacks, telescope, fzf-lua, then vim.ui.select', function()
    local orig = picker._available
    local installed = {}
    picker._available = function(module)
      return installed[module] == true
    end
    local names = {}
    for _, add in ipairs({ 'none', 'fzf-lua', 'telescope', 'snacks' }) do
      installed[add] = true
      local _, name = picker.adapter('auto')
      names[#names + 1] = name
    end
    picker._available = orig
    assert.are.same({ 'select', 'fzf_lua', 'telescope', 'snacks' }, names)
  end)
end)
