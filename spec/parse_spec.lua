local parse = require('scryvim.parse')

describe('parse', function()
  it('parses counts in every style', function()
    local cases = {
      { '4 Lightning Bolt', 4, 'Lightning Bolt' },
      { '4x Lightning Bolt', 4, 'Lightning Bolt' },
      { 'Lightning Bolt', 1, 'Lightning Bolt' },
      { '4 Lightning Bolt (M10) 146', 4, 'Lightning Bolt' },
      { '4 Lightning Bolt [M10]', 4, 'Lightning Bolt' },
      { '  12   Island  ', 12, 'Island' },
    }
    for _, c in ipairs(cases) do
      local p = parse.parse(c[1])
      assert.are.equal('card', p.kind, c[1])
      assert.are.equal(c[2], p.count, c[1])
      assert.are.equal(c[3], p.name, c[1])
    end
  end)

  it('round-trips prefix .. name .. suffix', function()
    for _, line in ipairs({ '4x Lightning Bolt (M10) 146', 'SB: 2 Duress', '  Bolt  ', '1 Fire // Ice [MH2]' }) do
      local p = parse.parse(line)
      assert.are.equal(line, p.prefix .. p.name .. p.suffix)
    end
  end)

  it('reports 0-based end-exclusive byte ranges', function()
    local p = parse.parse('4x Lightning Bolt (M10) 146')
    assert.are.same({ 0, 1 }, p.count_range)
    assert.are.same({ 3, 17 }, p.name_range)
    assert.are.equal('Lightning Bolt', ('4x Lightning Bolt (M10) 146'):sub(p.name_range[1] + 1, p.name_range[2]))
    assert.is_nil(parse.parse('Bolt').count_range)
  end)

  it('keeps SB: in the prefix', function()
    local p = parse.parse('SB: 2 Duress')
    assert.are.equal('card', p.kind)
    assert.are.equal(2, p.count)
    assert.are.equal('Duress', p.name)
    assert.are.equal('SB: 2 ', p.prefix)
  end)

  it('recognises sections, comments and blanks', function()
    for _, s in ipairs({ 'Deck', 'Sideboard', 'COMMANDER', 'Companion:', 'maybeboard' }) do
      assert.are.equal('section', parse.parse(s).kind, s)
    end
    assert.are.equal('comment', parse.parse('// burn').kind)
    assert.are.equal('comment', parse.parse('  # notes').kind)
    assert.are.equal('blank', parse.parse('   ').kind)
    assert.are.equal('blank', parse.parse('').kind)
  end)

  it('tells SB: card lines apart', function()
    assert.is_true(parse.is_sb(parse.parse('SB: 2 Duress')))
    assert.is_true(parse.is_sb(parse.parse('  sb:1 Duress')))
    assert.is_false(parse.is_sb(parse.parse('2 Duress')))
    assert.is_false(parse.is_sb(parse.parse('Sideboard')))
    assert.is_false(parse.is_sb(parse.parse('// SB: 2 Duress')))
  end)

  it('allows an empty name while typing', function()
    assert.is_nil(parse.card('4 '))
    local p = parse.card('4 ', true)
    assert.are.equal('', p.name)
    assert.are.same({ 2, 2 }, p.name_range)
  end)
end)

describe('parse count lines', function()
  local function query(line)
    local p = parse.parse(line)
    return p.kind == 'comment' and p.count == 'query' and { p.query, p.label } or nil
  end
  local function is_count(line, what)
    local p = parse.parse(line)
    return p.kind == 'comment' and p.count == what
  end

  it('reads count comment lines', function()
    assert.are.same({ 'otag:removal' }, query('// count: otag:removal'))
    assert.are.same({ 'produces:r', 'red sources' }, query('  // Count red sources:  produces:r '))
    assert.are.same({ 't:creature', 'creatures' }, query('# count creatures: t:creature'))
    assert.are.same({ 't:land' }, query('// count  : t:land'))
    assert.is_nil(query('// counterspells: t:instant'))
    assert.is_nil(query('// count:'))
    assert.is_nil(query('4 Count of Monte Cristo: the card'))
    assert.are.equal('card', parse.parse('4 Count of Monte Cristo: the card').kind)
  end)

  it('reads header-style count lines', function()
    assert.are.same({ 'o:changeling', 'changelings' }, query('# changelings (o:changeling)'))
    assert.are.same({ 'produces:r', 'Red sources' }, query('  // Red sources ( produces:r )  '))
    assert.are.same({ 't:creature' }, query('# (t:creature)'))
    assert.are.same(
      { 'otag:removal (t:instant or t:sorcery)', 'Removal' },
      query('# Removal (otag:removal (t:instant or t:sorcery))')
    )
    assert.are.same(
      { '(t:instant or t:sorcery) cmc<=2', 'Cheap spells' },
      query('# Cheap spells ((t:instant or t:sorcery) cmc<=2)')
    )
    assert.are.same({ 'o:draw', 'Card draw (cantrips too)' }, query('# Card draw (cantrips too) (o:draw)'))
    assert.are.same({ '!"Lightning Bolt"', 'Bolts' }, query('# Bolts (!"Lightning Bolt")'))
    assert.is_nil(query('# cut these (too slow)'))
    assert.is_nil(query('# Ramp (t:land) for now'))
    assert.is_nil(query('# Removal (otag:removal'))
    assert.is_nil(query('# Removal ()'))
  end)

  it('reads mana symbol lines', function()
    assert.is_true(is_count('// count mana symbols', 'mana'))
    assert.is_true(is_count('  # Count  Mana Symbols  ', 'mana'))
    assert.is_false(is_count('// count mana symbols: t:land', 'mana'))
    assert.is_false(is_count('// mana symbols', 'mana'))
    assert.is_nil(query('// count mana symbols'))
  end)

  it('reads card count lines', function()
    assert.is_true(is_count('// count cards', 'cards'))
    assert.is_true(is_count('  # Count  Cards  ', 'cards'))
    assert.is_false(is_count('// count cards: t:land', 'cards'))
    assert.are.same({ 't:land', 'cards' }, query('// count cards: t:land'))
    assert.is_false(is_count('// cards', 'cards'))
    assert.is_false(is_count('// count cards', 'mana'))
    assert.is_nil(query('// count cards'))
  end)

  it('keeps count lines as comments', function()
    assert.are.same({ kind = 'comment', count = 'mana' }, parse.parse('// count mana symbols'))
    assert.are.same(
      { kind = 'comment', count = 'query', query = 'produces:r', label = 'red sources' },
      parse.parse('// count red sources: produces:r')
    )
    assert.are.same({ kind = 'comment' }, parse.parse('// burn'))
  end)
end)

describe('parse trailing comments', function()
  after_each(function()
    parse.set_known(nil)
  end)

  local function card(line)
    local p = parse.parse(line)
    assert.are.equal('card', p.kind, line)
    return p
  end

  it('splits a comment off a card line', function()
    local line = '4 Delver of Secrets // flip early'
    local p = card(line)
    assert.are.equal(4, p.count)
    assert.are.equal('Delver of Secrets', p.name)
    assert.are.equal('flip early', p.comment)
    assert.are.same({ 20, #line }, p.comment_range)
    assert.are.equal('// flip early', line:sub(p.comment_range[1] + 1, p.comment_range[2]))
    assert.are.equal(line, p.prefix .. p.name .. p.suffix)
    assert.is_false(p.has_set)
  end)

  it('keeps the set code and number before a comment', function()
    local p = card('4x Lightning Bolt (M10) 146 // Best removal (in the format)')
    assert.are.equal('Lightning Bolt', p.name)
    assert.are.equal('m10', p.set)
    assert.are.equal('146', p.number)
    assert.are.equal('Best removal (in the format)', p.comment)
    p = card('SB: 2 Duress [M10] // vs combo')
    assert.are.equal('Duress', p.name)
    assert.are.equal('m10', p.set)
    assert.is_nil(p.number)
    assert.are.equal('vs combo', p.comment)
    assert.is_true(parse.is_sb(p))
  end)

  it('ignores parentheses in a comment', function()
    local p = card('4 Daze // free (pitch)')
    assert.are.equal('Daze', p.name)
    assert.is_nil(p.set)
    assert.is_false(p.has_set)
  end)

  it('takes # comments too', function()
    local p = card('4 Brainstorm  # with fetches')
    assert.are.equal('Brainstorm', p.name)
    assert.are.equal('with fetches', p.comment)
    p = card('2 Fire // Ice # Flexible')
    assert.are.equal('Fire // Ice', p.name)
    assert.are.equal('Flexible', p.comment)
  end)

  it('keeps split and double-faced names without card data', function()
    assert.are.equal('Fire // Ice', card('2 Fire // Ice').name)
    assert.is_nil(card('2 Fire // Ice').comment)
    assert.are.equal('Fire // Ice', card('1 Fire // Ice [MH2]').name)
    assert.are.equal(
      'Delver of Secrets // Insectile Aberration',
      card('4 Delver of Secrets // Insectile Aberration').name
    )
    local p = card('2 Fire // Ice // cast Ice side')
    assert.are.equal('Fire // Ice', p.name)
    assert.are.equal('cast Ice side', p.comment)
  end)

  it('uses card data to tell a capitalized comment from a face', function()
    local cards = { ['delver of secrets'] = true, ['fire // ice'] = true, ['fire'] = true }
    parse.set_known(function(name)
      return cards[name:lower()] == true
    end)
    local p = card('4 Delver of Secrets // Flip early')
    assert.are.equal('Delver of Secrets', p.name)
    assert.are.equal('Flip early', p.comment)
    p = card('2 Fire // Ice // Cast Ice side')
    assert.are.equal('Fire // Ice', p.name)
    assert.are.equal('Cast Ice side', p.comment)
    assert.are.equal('fire // ice', card('2 fire // ice').name)
    -- An unknown name falls back to the capital letter rule.
    p = card('4 Delvr of Secrets // flip')
    assert.are.equal('Delvr of Secrets', p.name)
  end)

  it('falls back when card data is not loaded', function()
    parse.set_known(function() end)
    assert.are.equal('Fire // Ice', card('2 Fire // Ice').name)
    assert.are.equal('Delver of Secrets', card('4 Delver of Secrets // flip early').name)
  end)

  it('treats an empty // as a comment, except while typing', function()
    local p = card('4 Delver of Secrets //')
    assert.are.equal('Delver of Secrets', p.name)
    assert.are.equal('', p.comment)
    p = parse.card('4 Fire // ', true)
    assert.are.equal('Fire //', p.name)
    assert.is_nil(p.comment)
  end)

  it('leaves comment and count lines alone', function()
    assert.are.same({ kind = 'comment' }, parse.parse('// Delver of Secrets // flip'))
    assert.are.same(
      { kind = 'comment', count = 'query', query = 't:creature', label = 'Threats' },
      parse.parse('// Threats (t:creature)')
    )
    assert.are.equal('cards', parse.parse('// count cards').count)
  end)
end)
