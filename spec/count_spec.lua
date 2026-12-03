local count = require('scryvim.count')
local data = require('scryvim.data')
local http = require('scryvim.http')

local CARDS = {
  ['lightning bolt'] = { name = 'Lightning Bolt' },
  ['mountain'] = { name = 'Mountain' },
  ['delver of secrets'] = { name = 'Delver of Secrets // Insectile Aberration' },
}

local function lookup(name)
  return CARDS[name:lower()]
end

describe('count.entries', function()
  it('sums quantities per card and resolves names through the store', function()
    local entries = count.entries({
      'Deck',
      '20 Mountain',
      '4 Lightning Bolt (M10) 146',
      '2x lightning bolt',
      'Delver of Secrets',
      '// comment',
      '',
      'Mystery Card',
    }, lookup)
    assert.are.same({
      { name = 'Mountain', count = 20, rows = { 2 } },
      { name = 'Lightning Bolt', count = 6, rows = { 3, 4 } },
      { name = 'Delver of Secrets // Insectile Aberration', count = 1, rows = { 5 } },
      { name = 'Mystery Card', count = 1, rows = { 8 } },
    }, entries)
  end)

  it('reads cards with trailing comments', function()
    local entries = count.entries({
      '20 Mountain // basics',
      '4 Lightning Bolt (M10) 146 // Burn (otag:burn)',
      '1 Delver of Secrets # flip early',
    }, lookup)
    assert.are.same({
      { name = 'Mountain', count = 20, rows = { 1 } },
      { name = 'Lightning Bolt', count = 4, rows = { 2 } },
      { name = 'Delver of Secrets // Insectile Aberration', count = 1, rows = { 3 } },
    }, entries)
  end)

  it('skips Sideboard, Maybeboard and SB: lines unless asked for all', function()
    local lines = {
      '4 Lightning Bolt',
      'SB: 2 Mountain',
      'Sideboard',
      '3 Mountain',
      'Commander',
      '1 Delver of Secrets',
    }
    assert.are.same({
      { name = 'Lightning Bolt', count = 4, rows = { 1 } },
      { name = 'Delver of Secrets // Insectile Aberration', count = 1, rows = { 6 } },
    }, count.entries(lines, lookup))
    assert.are.same({
      { name = 'Lightning Bolt', count = 4, rows = { 1 } },
      { name = 'Mountain', count = 5, rows = { 2, 4 } },
      { name = 'Delver of Secrets // Insectile Aberration', count = 1, rows = { 6 } },
    }, count.entries(lines, lookup, true))
  end)
end)

describe('count.stats', function()
  local STATS_CARDS = {
    ['mountain'] = { name = 'Mountain', type_line = 'Basic Land — Mountain' },
    ['lightning bolt'] = { name = 'Lightning Bolt', type_line = 'Instant', mana_cost = '{R}' },
    ["emeria's call"] = {
      name = "Emeria's Call // Emeria, Shattered Skyclave",
      type_line = 'Sorcery // Land',
      card_faces = {
        { name = "Emeria's Call", type_line = 'Sorcery', mana_cost = '{4}{W}{W}{W}' },
        { name = 'Emeria, Shattered Skyclave', type_line = 'Land', mana_cost = '' },
      },
    },
  }
  local entries = {
    { name = 'Mountain', count = 20 },
    { name = 'Lightning Bolt', count = 4 },
    { name = "Emeria's Call", count = 1 },
    { name = 'Mystery Card', count = 2 },
  }

  it('totals cards, lands and mana symbols with card data', function()
    local stats = count.stats(entries, function(name)
      return STATS_CARDS[name:lower()]
    end)
    assert.are.equal(27, stats.cards)
    assert.are.equal(21, stats.lands)
    assert.are.equal(4, stats.mana.R)
    assert.is_true(stats.mana.W > 0)
  end)

  it('leaves lands and mana out without card data', function()
    local stats = count.stats(entries, nil)
    assert.are.same({ cards = 27 }, stats)
  end)

  it('counts an empty deck', function()
    assert.are.same({ cards = 0, lands = 0, mana = {} }, count.stats({}, lookup))
  end)
end)

describe('count.batches', function()
  it('keeps every query within the limit', function()
    local names = {}
    for i = 1, 120 do
      names[i] = ('Card Number %03d'):format(i)
    end
    local batches = assert(count.batches('otag:removal', names))
    assert.is_true(#batches > 1)
    local seen = 0
    for _, b in ipairs(batches) do
      assert.is_true(#count.build_query('otag:removal', b) <= count.MAX_QUERY)
      seen = seen + #b
    end
    assert.are.equal(120, seen)
  end)

  it('escapes quotes in names', function()
    assert.are.equal(
      '(c:r) (!\'"Ach! Hans, Run!"\' or !"Mountain")',
      count.build_query('c:r', { '"Ach! Hans, Run!"', 'Mountain' })
    )
  end)

  it('rejects a query that cannot fit with any name', function()
    local _, err = count.batches(('x'):rep(1000), { 'Mountain' })
    assert.truthy(err:find('too long', 1, true))
  end)
end)

describe('count.run', function()
  local orig = http.get_json
  local requests

  -- Scryfall stand-in: the matching card names, by full name. Honors
  -- `opts.wanted` like the real queue, checked when the reply would go.
  local function serve(matching)
    http.get_json = function(url, cb, opts)
      if opts and opts.wanted then
        local wanted = opts.wanted
        local inner = cb
        cb = function(...)
          if not wanted() then
            return inner(http.DROPPED)
          end
          inner(...)
        end
      end
      local query = vim.uri_decode(url:match('q=(.*)$'))
      requests[#requests + 1] = query
      local data = {}
      for name in query:gmatch('!"(.-)"') do
        if matching[name] then
          data[#data + 1] = { name = matching[name] == true and name or matching[name] }
        end
      end
      vim.schedule(function()
        cb(nil, { object = 'list', data = data })
      end)
    end
  end

  local function run(query, entries)
    local done, err, result = false, nil, nil
    count.run(query, entries, function(e, r)
      done, err, result = true, e, r
    end)
    assert(vim.wait(3000, function()
      return done
    end))
    return err, result
  end

  local dir

  before_each(function()
    requests = {}
    dir = vim.fn.tempname()
    vim.fn.mkdir(dir, 'p')
    vim.g.scryvim = { cache_dir = dir, auto_download = false }
    data._reset()
    count._reset()
  end)

  after_each(function()
    http.get_json = orig
    data._reset()
    count._reset()
    vim.g.scryvim = nil
  end)

  it('totals matches by quantity', function()
    serve({ Mountain = true, ['Lightning Bolt'] = true })
    local err, result = run('produces:r', {
      { name = 'Mountain', count = 20 },
      { name = 'Lightning Bolt', count = 4 },
      { name = 'Island', count = 10 },
    })
    assert.is_nil(err)
    assert.are.equal(24, result.total)
    assert.are.same({ { name = 'Mountain', count = 20 }, { name = 'Lightning Bolt', count = 4 } }, result.matches)
    assert.are.equal(1, #requests)
    assert.truthy(requests[1]:find('(produces:r) (', 1, true))
  end)

  it('ignores cards that only share a face name', function()
    serve({ ['Lightning Bolt'] = 'Emeritus of Conflict // Lightning Bolt' })
    local _, result = run('t:creature', { { name = 'Lightning Bolt', count = 4 } })
    assert.are.equal(0, result.total)
  end)

  it('matches a front-face name the store did not resolve', function()
    http.get_json = function(_, cb)
      vim.schedule(function()
        cb(nil, {
          data = {
            { name = 'Delver of Secrets // Insectile Aberration', card_faces = { { name = 'Delver of Secrets' } } },
          },
        })
      end)
    end
    local _, result = run('t:human', { { name = 'Delver of Secrets', count = 4 } })
    assert.are.equal(4, result.total)
  end)

  it('only asks about cards it has not seen for that query', function()
    serve({ Mountain = true })
    run('produces:r', { { name = 'Mountain', count = 20 } })
    local _, result = run('produces:r', { { name = 'Mountain', count = 21 }, { name = 'Island', count = 1 } })
    assert.are.equal(21, result.total)
    assert.are.equal(2, #requests)
    assert.falsy(requests[2]:find('Mountain', 1, true))
    run('produces:r', { { name = 'Mountain', count = 21 }, { name = 'Island', count = 1 } })
    assert.are.equal(2, #requests)
  end)

  it('treats terms Scryfall ignored as an error', function()
    http.get_json = function(_, cb)
      vim.schedule(function()
        cb(nil, {
          object = 'list',
          data = { { name = 'Mountain' } },
          warnings = { 'Invalid expression “prodces:r” was ignored. Unknown keyword “prodces”.' },
        })
      end)
    end
    local err, result = run('prodces:r', { { name = 'Mountain', count = 20 } })
    assert.is_nil(result)
    assert.are.equal('Invalid expression “prodces:r”. Unknown keyword “prodces”.', err)
  end)

  it('surfaces errors without caching', function()
    http.get_json = function(_, cb)
      vim.schedule(function()
        cb('Scryfall error (bad_request): bad query')
      end)
    end
    local err = run('(', { { name = 'Mountain', count = 1 } })
    assert.truthy(err:find('bad query', 1, true))
    serve({ Mountain = true })
    local _, result = run('(', { { name = 'Mountain', count = 1 } })
    assert.are.equal(1, result.total)
  end)

  it('waits on a query already on the way instead of asking again', function()
    serve({ Mountain = true })
    local results = {}
    for i = 1, 2 do
      count.run('produces:r', { { name = 'Mountain', count = 20 }, { name = 'Island', count = i } }, function(err, r)
        results[i] = { err = err, r = r }
      end)
    end
    assert(vim.wait(1000, function()
      return results[1] and results[2]
    end))
    assert.are.equal(1, #requests)
    assert.are.equal(20, results[1].r.total)
    assert.are.equal(20, results[2].r.total)
  end)

  it('drops a request no count wants any more', function()
    serve({ Mountain = true })
    local stale, results = false, {}
    count.run('produces:r', { { name = 'Mountain', count = 20 } }, function(err, r)
      results[1] = { err = err, r = r }
    end, {
      wanted = function()
        return not stale
      end,
    })
    stale = true
    assert(vim.wait(1000, function()
      return results[1]
    end))
    assert.are.equal(http.DROPPED, results[1].err)
    -- Not cached: the next count asks again.
    local _, result = run('produces:r', { { name = 'Mountain', count = 20 } })
    assert.are.equal(20, result.total)
    assert.are.equal(2, #requests)
  end)

  it('keeps a request that another count still wants', function()
    serve({ Mountain = true })
    local results = {}
    count.run('produces:r', { { name = 'Mountain', count = 20 } }, function(err, r)
      results[1] = { err = err, r = r }
    end, {
      wanted = function()
        return false
      end,
    })
    local _, result = run('produces:r', { { name = 'Mountain', count = 20 } })
    assert.are.equal(20, result.total)
    assert.are.equal(1, #requests)
  end)

  it('does not ask about names the card data does not know', function()
    data.index({ { name = 'Mountain' } })
    serve({ Mountain = true })
    local _, result = run('produces:r', { { name = 'Mountain', count = 20 }, { name = 'Sol Rin', count = 1 } })
    assert.are.equal(20, result.total)
    assert.are.equal(1, #requests)
    assert.falsy(requests[1]:find('Sol Rin', 1, true))
    -- Nothing left to ask about: no request at all.
    run('produces:r', { { name = 'Sol', count = 1 } })
    assert.are.equal(1, #requests)
  end)

  it('answers from the card data without asking Scryfall', function()
    data.index({
      { name = 'Mountain', type_line = 'Basic Land — Mountain', cmc = 0, colors = {} },
      { name = 'Lightning Bolt', type_line = 'Instant', cmc = 1, colors = { 'R' } },
    })
    serve({})
    local err, result = run('t:instant c:r', {
      { name = 'Mountain', count = 20 },
      { name = 'Lightning Bolt', count = 4 },
    })
    assert.is_nil(err)
    assert.are.equal(4, result.total)
    assert.are.same({ { name = 'Lightning Bolt', count = 4 } }, result.matches)
    assert.are.equal(0, #requests)
  end)

  it('asks Scryfall only about the cards the card data leaves in doubt', function()
    data.index({
      { name = 'Mountain', type_line = 'Basic Land — Mountain' },
      { name = 'Island', type_line = 'Basic Land — Island' },
      { name = 'Lightning Bolt', type_line = 'Instant' },
    })
    serve({ Mountain = true })
    local _, result = run('t:land otag:red-source', {
      { name = 'Mountain', count = 20 },
      { name = 'Island', count = 10 },
      { name = 'Lightning Bolt', count = 4 },
    })
    assert.are.equal(20, result.total)
    assert.are.equal(1, #requests)
    assert.truthy(requests[1]:find('!"Mountain"', 1, true))
    assert.truthy(requests[1]:find('!"Island"', 1, true))
    assert.falsy(requests[1]:find('Lightning Bolt', 1, true))
  end)

  it('does not resend a query Scryfall warned about', function()
    http.get_json = function(_, cb)
      requests[#requests + 1] = true
      vim.schedule(function()
        cb(nil, { object = 'list', data = {}, warnings = { 'Unknown keyword “prodces”.' } })
      end)
    end
    local err = run('prodces:r', { { name = 'Mountain', count = 20 } })
    assert.truthy(err:find('prodces', 1, true))
    err = run('prodces:r', { { name = 'Island', count = 1 } })
    assert.truthy(err:find('prodces', 1, true))
    assert.are.equal(1, #requests)
  end)

  describe('on disk', function()
    local function write_meta(version)
      local f = assert(io.open(dir .. '/meta.json', 'w'))
      f:write(vim.json.encode({ updated_at = version }))
      f:close()
    end

    it('keeps answers across sessions for the same card data', function()
      write_meta('v1')
      serve({ Mountain = true })
      run('produces:r', { { name = 'Mountain', count = 20 }, { name = 'Island', count = 1 } })
      count.save()
      count._reset()
      local _, result = run('produces:r', { { name = 'Mountain', count = 20 }, { name = 'Island', count = 1 } })
      assert.are.equal(20, result.total)
      assert.are.equal(1, #requests)
    end)

    it('drops saved answers when the card data changes', function()
      write_meta('v1')
      serve({ Mountain = true })
      run('produces:r', { { name = 'Mountain', count = 20 } })
      count.save()
      count._reset()
      write_meta('v2')
      run('produces:r', { { name = 'Mountain', count = 20 } })
      assert.are.equal(2, #requests)
    end)

    it('keeps answers another instance saved in the meantime', function()
      write_meta('v1')
      serve({ Mountain = true })
      run('produces:r', { { name = 'Mountain', count = 20 } })
      -- Another instance sharing the cache dir saves first.
      local f = assert(io.open(dir .. '/counts.json', 'w'))
      f:write(vim.json.encode({ version = 'v1', queries = { ['produces:r'] = { island = true } } }))
      f:close()
      count.save()
      count._reset()
      local _, result = run('produces:r', { { name = 'Mountain', count = 20 }, { name = 'Island', count = 1 } })
      assert.are.equal(21, result.total)
      assert.are.equal(1, #requests)
    end)

    it('saves nothing without card data on disk', function()
      serve({ Mountain = true })
      run('produces:r', { { name = 'Mountain', count = 20 } })
      count.save()
      assert.is_nil(vim.uv.fs_stat(dir .. '/counts.json'))
    end)
  end)
end)
