-- Talks to the real Scryfall API. Opt in with SCRYVIM_LIVE=1.
-- Makes a handful of rate-limited requests and downloads the Oracle Cards
-- bulk file and the oracle tag list once.
local live = os.getenv('SCRYVIM_LIVE') == '1'
local suite = live and describe or pending

local function await(start, timeout)
  local done, a, b = false, nil, nil
  start(function(x, y)
    done, a, b = true, x, y
  end)
  assert(
    vim.wait(timeout or 30000, function()
      return done
    end, 50),
    'timed out'
  )
  return a, b
end

suite('Scryfall (live)', function()
  local http = require('scryvim.http')
  local picker = require('scryvim.picker')

  it('serves bulk-data metadata for Oracle Cards', function()
    local err, bulk = await(function(cb)
      http.get_json(require('scryvim.data').BULK_URL, cb)
    end)
    assert.is_nil(err)
    assert.are.equal('oracle_cards', bulk.type, vim.inspect(bulk))
    assert.truthy((bulk.jsonl_download_uri or bulk.download_uri or ''):match('^https://'), vim.inspect(bulk))
    assert.are.equal('string', type(bulk.updated_at))
  end)

  it('searches and pages results through build.strip', function()
    local err, cards = await(function(cb)
      picker.fetch('!"Lightning Bolt"', 1, cb)
    end)
    assert.is_nil(err)
    -- Exact-name search also matches cards with a "Lightning Bolt" face.
    local bolt = vim.iter(cards):find(function(c)
      return c.name == 'Lightning Bolt'
    end)
    assert.truthy(bolt, vim.inspect(cards))
    -- Legalities come through only where the card is banned or restricted,
    -- which changes with ban announcements, so they are checked apart.
    for format, status in pairs(bolt.legalities or {}) do
      assert.truthy(status == 'banned' or status == 'restricted', format .. ': ' .. status)
    end
    local keys = vim.tbl_filter(function(k)
      return k ~= 'legalities' and k ~= 'game_changer'
    end, vim.tbl_keys(bolt))
    assert.are.same({
      'cmc',
      'color_identity',
      'colors',
      'image',
      'keywords',
      'mana_cost',
      'name',
      'oracle_id',
      'oracle_text',
      'scryfall_uri',
      'type_line',
    }, vim.fn.sort(keys))
    assert.are.equal('{R}', bolt.mana_cost)
    -- The image path, without its `?<timestamp>` query.
    assert.truthy(bolt.image:match('^front/%x/%x/[%x-]+%.jpg$'), bolt.image)

    err, cards = await(function(cb)
      picker.fetch('t:goblin', 2, cb)
    end)
    assert.is_nil(err)
    -- Over 175 goblins exist, so this needs page 2 and stops there.
    assert.are.equal(350, #cards)
  end)

  it('returns an empty list when a search matches nothing', function()
    local err, cards = await(function(cb)
      picker.fetch('name:zzqqxxnotacard', 1, cb)
    end)
    assert.is_nil(err)
    assert.are.same({}, cards)
  end)

  it('counts deck cards matching a query', function()
    local err, result = await(function(cb)
      require('scryvim.count').run('otag:removal or produces:r', {
        { name = 'Mountain', count = 20 },
        { name = 'Lightning Bolt', count = 4 },
        { name = 'Island', count = 10 },
        { name = '"Ach! Hans, Run!"', count = 1 },
      }, cb)
    end)
    assert.is_nil(err)
    assert.are.equal(24, result.total, vim.inspect(result))
  end)

  it('looks up printings by set and number, and by set and name', function()
    vim.g.scryvim = { cache_dir = vim.fn.tempname(), auto_download = false }
    local printings = require('scryvim.printings')
    printings._reset()
    local wanted = printings.wanted({ '4 Lightning Bolt (M10) 146', '1 Counterspell [TMP]', '1 Island (ZZZ) 1' })
    local problems = await(function(cb)
      printings.resolve(wanted, cb)
    end)
    assert.are.same({ { key = 'zzz/1', missing = true } }, problems)
    local bolt = printings.get('m10/146')
    assert.are.equal('Lightning Bolt', bolt.name)
    assert.are.equal('https://scryfall.com/card/m10/146/lightning-bolt', bolt.scryfall_uri)
    assert.truthy(bolt.image:match('^front/%x/%x/[%x-]+%.jpg$'), bolt.image)
    assert.are.equal('Counterspell', printings.get('tmp//counterspell').name)
  end)

  it('surfaces Scryfall errors outside /cards/search', function()
    local err = await(function(cb)
      http.get_json('https://api.scryfall.com/cards/named?exact=zzqqxxnotacard', cb)
    end)
    assert.are.equal('string', type(err))
    assert.truthy(err:find('not_found', 1, true), err)
  end)

  it('downloads and builds the full card store', function()
    local dir = vim.fn.tempname()
    vim.g.scryvim = { cache_dir = dir, auto_download = false }
    local data = require('scryvim.data')
    data._reset()
    local start = vim.uv.hrtime()
    local err = await(function(cb)
      data.update({ force = true }, cb)
    end, 600000)
    assert.is_nil(err)
    print(('\nfull update: %.1fs, %d cards'):format((vim.uv.hrtime() - start) / 1e9, data.info().count))

    assert.is_true(data.info().count > 25000)
    assert.are.equal('{R}', data.get('Lightning Bolt').mana_cost)
    assert.are.equal('Delver of Secrets // Insectile Aberration', data.get('Delver of Secrets').name)
    assert.truthy(data.get('Lightning Bolt').image:match('^front/'))
    assert.truthy(data.get('Delver of Secrets').card_faces[2].image:match('^back/'))
    assert.is_true(data.current())
    assert.are.equal('Lightning Bolt', data.complete('lightning bo')[1].name)
    assert.is_nil(data.get('Goblin'), 'tokens should be filtered')
    assert.is_nil(vim.uv.fs_stat(dir .. '/oracle-cards.jsonl.gz'), 'bulk download should be removed')

    data._reset()
    start = vim.uv.hrtime()
    assert(data.load_file(dir .. '/cards.json'))
    print(('cold load: %.0f ms'):format((vim.uv.hrtime() - start) / 1e6))
  end)

  it('downloads the oracle tag list and finds the tags of a card', function()
    vim.g.scryvim = { cache_dir = vim.fn.tempname(), auto_download = false }
    local tags = require('scryvim.tags')
    tags._reset()
    local err = await(function(cb)
      tags.update(cb)
    end, 600000)
    assert.is_nil(err)
    local bolt = require('scryvim.data').get('Lightning Bolt')
    local labels = tags.get(bolt and bolt.oracle_id or '4457ed35-7c10-48c8-9776-456485fdf070')
    assert.truthy(vim.tbl_contains(labels, 'removal'), vim.inspect(labels))
  end)
end)
