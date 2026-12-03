local query = require('scryvim.query')

local BOLT = {
  name = 'Lightning Bolt',
  cmc = 1,
  type_line = 'Instant',
  oracle_text = 'Lightning Bolt deals 3 damage to any target.',
  colors = { 'R' },
  color_identity = { 'R' },
  keywords = {},
}
local ELVES = {
  name = 'Llanowar Elves',
  cmc = 1,
  type_line = 'Creature — Elf Druid',
  oracle_text = '{T}: Add {G}.',
  power = '1',
  toughness = '1',
  colors = { 'G' },
  color_identity = { 'G' },
  keywords = {},
}
local GOYF = {
  name = 'Tarmogoyf',
  cmc = 2,
  type_line = 'Creature — Lhurgoyf',
  oracle_text = "Tarmogoyf's power is equal to the number of card types among cards in all graveyards.",
  power = '*',
  toughness = '1+*',
  colors = { 'G' },
  color_identity = { 'G' },
  keywords = {},
}
local VAULT = {
  name = "Lim-Dûl's Vault",
  cmc = 2,
  type_line = 'Instant',
  oracle_text = 'Look at the top five cards of your library.',
  colors = { 'U', 'B' },
  color_identity = { 'U', 'B' },
  keywords = {},
}
local DELVER = {
  name = 'Delver of Secrets // Insectile Aberration',
  cmc = 1,
  type_line = 'Creature — Human Wizard // Creature — Human Insect',
  color_identity = { 'U' },
  keywords = { 'Flying', 'Transform' },
  card_faces = {
    {
      name = 'Delver of Secrets',
      type_line = 'Creature — Human Wizard',
      oracle_text = 'At the beginning of your upkeep, look at the top card of your library.',
      power = '1',
      toughness = '1',
      colors = { 'U' },
    },
    {
      name = 'Insectile Aberration',
      type_line = 'Creature — Human Insect',
      oracle_text = 'Flying',
      power = '3',
      toughness = '2',
      colors = { 'U' },
    },
  },
}
local ISLAND = {
  name = 'Island',
  cmc = 0,
  type_line = 'Basic Land — Island',
  oracle_text = '({T}: Add {U}.)',
  colors = {},
  color_identity = { 'U' },
  keywords = {},
}

local function judge(q, card)
  local fn = assert(query.compile(q), q)
  return fn(card)
end

describe('query.compile', function()
  it('matches types and oracle text across faces', function()
    assert.is_true(judge('t:instant', BOLT))
    assert.is_false(judge('t:creature', BOLT))
    assert.is_true(judge('t:insect', DELVER))
    assert.is_true(judge('type:"elf druid"', ELVES))
    assert.is_true(judge('o:flying', DELVER))
    assert.is_true(judge('o:"any target"', BOLT))
  end)

  it('leaves ~ to Scryfall, and reminder text to fo:', function()
    assert.is_nil(judge('o:"~ deals 3"', BOLT))
    assert.is_true(judge('o:"lightning bolt deals"', BOLT))
    assert.is_false(judge('o:"add {u}"', ISLAND))
    assert.is_true(judge('fo:"add {u}"', ISLAND))
  end)

  it('compares mana value, power and toughness', function()
    assert.is_true(judge('mv<=1', BOLT))
    assert.is_false(judge('cmc>=2', BOLT))
    assert.is_true(judge('manavalue=2', GOYF))
    assert.is_true(judge('pow>=1', ELVES))
    assert.is_false(judge('tou>1', ELVES))
  end)

  it('leaves star powers and faces to Scryfall', function()
    assert.is_nil(judge('pow>=1', GOYF))
    assert.is_nil(judge('pow>=3', DELVER))
  end)

  it('reads colors like Scryfall: c: is at least, id: at most', function()
    assert.is_true(judge('c:r', BOLT))
    assert.is_false(judge('c:u', BOLT))
    assert.is_true(judge('c:u', VAULT))
    assert.is_true(judge('c:dimir', VAULT))
    assert.is_false(judge('c=u', VAULT))
    assert.is_true(judge('c<=ub', VAULT))
    assert.is_true(judge('c:m', VAULT))
    assert.is_false(judge('c:m', BOLT))
    assert.is_true(judge('c:c', ISLAND))
    assert.is_false(judge('c:c', BOLT))
    assert.is_true(judge('id:ur', BOLT))
    assert.is_false(judge('id:ur', VAULT))
    assert.is_true(judge('id:blue', ISLAND))
    assert.is_true(judge('c:u', DELVER))
  end)

  it('matches double-faced colors if either face does', function()
    local land_back = {
      name = 'Westvale Abbey // Ormendahl, Profane Prince',
      cmc = 0,
      type_line = 'Land // Legendary Creature — Demon',
      card_faces = {
        { name = 'Westvale Abbey', colors = {} },
        { name = 'Ormendahl, Profane Prince', colors = { 'B' } },
      },
    }
    assert.is_true(judge('c:c', land_back))
    assert.is_true(judge('c:b', land_back))
    assert.is_false(judge('c:m', land_back))
    assert.is_nil(judge('c:r', { name = 'Old Cache', card_faces = { { name = 'A' } } }))
  end)

  it('leaves cards Scryfall searches skip to Scryfall', function()
    assert.is_nil(judge('t:instant', vim.tbl_extend('force', BOLT, { extra = true })))
  end)

  it('matches keywords whole', function()
    assert.is_true(judge('kw:flying', DELVER))
    assert.is_false(judge('kw:fly', DELVER))
  end)

  it('combines terms with three-valued logic', function()
    assert.is_true(judge('t:instant c:r', BOLT))
    assert.is_true(judge('t:creature or t:instant', BOLT))
    assert.is_true(judge('t:creature OR (t:instant mv=1)', BOLT))
    assert.is_false(judge('-t:instant', BOLT))
    assert.is_true(judge('-(c:u or c:g)', BOLT))
    -- Unknown terms are "can't tell", unless the rest decides.
    assert.is_nil(judge('otag:burn', BOLT))
    assert.is_nil(judge('t:instant otag:burn', BOLT))
    assert.is_false(judge('t:creature otag:burn', BOLT))
    assert.is_true(judge('t:instant or otag:burn', BOLT))
    assert.is_nil(judge('-otag:burn', BOLT))
    assert.is_nil(judge('bolt', BOLT))
    assert.is_nil(judge('!"Lightning Bolt"', BOLT))
  end)

  it('cannot read unbalanced queries', function()
    assert.is_nil(query.compile('(t:instant'))
    assert.is_nil(query.compile('t:instant)'))
    assert.is_nil(query.compile('o:"unclosed'))
    assert.is_nil(query.compile(''))
  end)
end)
