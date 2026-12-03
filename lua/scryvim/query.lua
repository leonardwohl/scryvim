--- Answer common Scryfall query terms from the local card data, so most
--- count lines need no request.
---
--- `compile(query)` gives a function that says, for one card, whether the
--- query matches: true, false, or nil when it can't tell. Terms it doesn't
--- know (`otag:`, `f:`, `is:`, bare words, ...) and cases it isn't sure of
--- (a `*` power, a card data cache without colors) are nil, and the logic is
--- three-valued, so `t:land otag:fetchland` is false for every nonland
--- without asking Scryfall, and only the lands go on to Scryfall.
local M = {}

local NUMERIC = {
  mv = 'cmc',
  cmc = 'cmc',
  manavalue = 'cmc',
  pow = 'power',
  power = 'power',
  tou = 'toughness',
  toughness = 'toughness',
  loy = 'loyalty',
  loyalty = 'loyalty',
}

local COLOR_KEYS = { c = 'colors', color = 'colors', id = 'identity', identity = 'identity', ci = 'identity' }

--- Color names Scryfall takes in `c:` and `id:`, as WUBRG letters.
local COLOR_NAMES = {
  white = 'w',
  blue = 'u',
  black = 'b',
  red = 'r',
  green = 'g',
  azorius = 'wu',
  dimir = 'ub',
  rakdos = 'br',
  gruul = 'rg',
  selesnya = 'gw',
  orzhov = 'wb',
  izzet = 'ur',
  golgari = 'bg',
  boros = 'rw',
  simic = 'gu',
  bant = 'gwu',
  esper = 'wub',
  grixis = 'ubr',
  jund = 'brg',
  naya = 'rgw',
  abzan = 'wbg',
  jeskai = 'urw',
  sultai = 'bgu',
  mardu = 'rwb',
  temur = 'gur',
}

local function cmp(a, op, b)
  if op == ':' or op == '=' then
    return a == b
  elseif op == '!=' then
    return a ~= b
  elseif op == '<' then
    return a < b
  elseif op == '>' then
    return a > b
  elseif op == '<=' then
    return a <= b
  elseif op == '>=' then
    return a >= b
  end
end

-- The card's faces, or the card itself when it has none.
local function faces(card)
  return type(card.card_faces) == 'table' and #card.card_faces > 0 and card.card_faces or { card }
end

local function lower_field(card, field)
  local parts = {}
  for _, f in ipairs(faces(card)) do
    if type(f[field]) == 'string' then
      parts[#parts + 1] = f[field]:lower()
    end
  end
  if #parts == 0 and type(card[field]) == 'string' then
    parts[1] = card[field]:lower()
  end
  return parts
end

-- Oracle text of each face, lowercased, with the face's own name as `~`
-- (Scryfall's stand-in for "this card"), without reminder text unless
-- `full`.
local function oracle(card, full)
  local out = {}
  for _, f in ipairs(faces(card)) do
    local text = type(f.oracle_text) == 'string' and f.oracle_text or (f == card and '' or nil)
    if text then
      text = text:lower()
      if not full then
        text = text:gsub('%b()', '')
      end
      for _, n in ipairs({ f.name, card.name }) do
        if type(n) == 'string' and n ~= '' then
          text = text:gsub(vim.pesc(n:lower()), '~')
        end
      end
      out[#out + 1] = text
    end
  end
  return out
end

local function any_contains(parts, needle)
  for _, p in ipairs(parts) do
    if p:find(needle, 1, true) then
      return true
    end
  end
  return false
end

-- Set of WUBRG letters from a value, or nil when it isn't a plain color
-- spec. `c` alone is colorless; `m` is multicolored.
local function color_set(value)
  local v = value:lower()
  if v == 'c' or v == 'colorless' then
    return {}, 'colorless'
  elseif v == 'm' or v == 'multicolor' or v == 'multicolored' then
    return nil, 'multi'
  end
  v = COLOR_NAMES[v] or v
  if not v:match('^[wubrg]+$') then
    return nil
  end
  local set = {}
  for ch in v:gmatch('.') do
    set[ch] = true
  end
  return set
end

local function card_colors(card, which)
  local list
  if which == 'identity' then
    list = card.color_identity
  else
    list = card.colors
    if list == nil and type(card.card_faces) == 'table' then
      -- Double-faced cards keep their colors on the faces.
      local union, any = {}, false
      for _, f in ipairs(card.card_faces) do
        if type(f.colors) == 'table' then
          any = true
          for _, c in ipairs(f.colors) do
            union[#union + 1] = c
          end
        end
      end
      list = any and union or nil
    end
  end
  if type(list) ~= 'table' then
    return nil
  end
  local set, n = {}, 0
  for _, c in ipairs(list) do
    local k = type(c) == 'string' and c:lower()
    if k and not set[k] then
      set[k] = true
      n = n + 1
    end
  end
  return set, n
end

local function subset(a, b)
  for k in pairs(a) do
    if not b[k] then
      return false
    end
  end
  return true
end

local function size(s)
  local n = 0
  for _ in pairs(s) do
    n = n + 1
  end
  return n
end

local function color_term(which, op, value)
  local want, special = color_set(value)
  if special == 'multi' then
    if op ~= ':' and op ~= '=' then
      return nil
    end
    return function(card)
      local _, n = card_colors(card, which)
      if n == nil then
        return nil
      end
      return n >= 2
    end
  end
  if not want then
    return nil
  end
  -- `c:` means at least these colors; `id:` at most (fits a commander).
  if op == ':' then
    op = which == 'identity' and '<=' or '>='
  end
  if special == 'colorless' and which == 'colors' and op == '>=' then
    op = '='
  end
  local nwant = size(want)
  return function(card)
    local have, n = card_colors(card, which)
    if not have then
      return nil
    end
    local sub, sup = subset(have, want), subset(want, have)
    if op == '=' then
      return sub and sup
    elseif op == '!=' then
      return not (sub and sup)
    elseif op == '<=' then
      return sub
    elseif op == '>=' then
      return sup
    elseif op == '<' then
      return sub and n < nwant
    elseif op == '>' then
      return sup and n > nwant
    end
  end
end

local function numeric_term(field, op, value)
  local want = tonumber(value)
  if not want then
    return nil
  end
  return function(card)
    local v = card[field]
    if field ~= 'cmc' then
      -- Plain numbers only: `*`, `1+*` and faces are left to Scryfall.
      if type(v) ~= 'string' or not v:match('^%-?%d+$') then
        return nil
      end
      v = tonumber(v)
    end
    if type(v) ~= 'number' then
      return nil
    end
    return cmp(v, op, want)
  end
end

--- A matcher for one `key<op>value` term, or nil when it isn't one we
--- answer locally.
local function term(key, op, value)
  key = key:lower()
  if key == 't' or key == 'type' then
    if op ~= ':' or value == '' then
      return nil
    end
    local needle = value:lower()
    return function(card)
      return any_contains(lower_field(card, 'type_line'), needle)
    end
  elseif key == 'o' or key == 'oracle' or key == 'fo' or key == 'fulloracle' then
    if op ~= ':' or value == '' then
      return nil
    end
    local needle, full = value:lower(), key == 'fo' or key == 'fulloracle'
    return function(card)
      return any_contains(oracle(card, full), needle)
    end
  elseif key == 'kw' or key == 'keyword' then
    if op ~= ':' or value == '' then
      return nil
    end
    local needle = value:lower()
    return function(card)
      if type(card.keywords) ~= 'table' then
        return nil
      end
      for _, k in ipairs(card.keywords) do
        if type(k) == 'string' and k:lower() == needle then
          return true
        end
      end
      return false
    end
  elseif NUMERIC[key] then
    return numeric_term(NUMERIC[key], op, value)
  elseif COLOR_KEYS[key] then
    return color_term(COLOR_KEYS[key], op, value)
  end
  return nil
end

local UNKNOWN = function()
  return nil
end

--- Split `query` into tokens: `(`, `)`, `or`, `and`, and terms
--- `{ neg, key, op, value }` (key nil for a bare word). Nil when it can't
--- be read (an unclosed quote, a regex).
local function tokenize(query)
  local out, i, n = {}, 1, #query
  while i <= n do
    local ch = query:sub(i, i)
    if ch:match('%s') then
      i = i + 1
    elseif ch == '(' or ch == ')' then
      out[#out + 1] = ch
      i = i + 1
    elseif ch == '-' and query:sub(i + 1, i + 1) == '(' then
      out[#out + 1] = '-('
      i = i + 2
    else
      local neg = false
      if ch == '-' then
        neg, i = true, i + 1
      end
      local key, op, after = query:match('^([%a_]+)([:=<>!]=?)()', i)
      if key and (op == '!' or op == '=<' or op == '=>') then
        key = nil
      end
      local value
      if key then
        i = after
      end
      if not key and query:sub(i, i) == '!' then
        -- `!"Exact Name"`: read whole, left to Scryfall.
        i = i + 1
      end
      local q = query:sub(i, i)
      if q == '"' or q == "'" then
        local close = query:find(q, i + 1, true)
        if not close then
          return nil
        end
        value, i = query:sub(i + 1, close - 1), close + 1
      elseif q == '/' and key then
        return nil
      else
        local s, e = query:find('^[^%s()]+', i)
        if s then
          value, i = query:sub(s, e), e + 1
        else
          value = ''
        end
      end
      local word = not key and not neg and value:lower()
      if word == 'or' or word == 'and' then
        out[#out + 1] = word
      else
        out[#out + 1] = { neg = neg, key = key, op = op, value = value }
      end
    end
  end
  return out
end

-- Three-valued logic: nil is "can't tell".
local function k_not(a)
  if a == nil then
    return nil
  end
  return not a
end

--- Compile `query` into `fn(card) -> true|false|nil`, or nil when the
--- query can't be read at all.
---@param query string
---@return (fun(card: table): boolean|nil)|nil
function M.compile(query)
  local tokens = tokenize(query)
  if not tokens or #tokens == 0 then
    return nil
  end
  local pos = 1
  local parse_or

  local function parse_atom()
    local t = tokens[pos]
    if t == '(' or t == '-(' then
      pos = pos + 1
      local inner = parse_or()
      if not inner or tokens[pos] ~= ')' then
        return nil
      end
      pos = pos + 1
      if t == '-(' then
        return function(card)
          return k_not(inner(card))
        end
      end
      return inner
    elseif type(t) == 'table' then
      pos = pos + 1
      local fn = t.key and term(t.key, t.op, t.value) or UNKNOWN
      fn = fn or UNKNOWN
      if t.neg then
        local f = fn
        return function(card)
          return k_not(f(card))
        end
      end
      return fn
    end
    return nil
  end

  local function parse_and()
    local parts = {}
    while true do
      local t = tokens[pos]
      if t == nil or t == ')' or t == 'or' then
        break
      end
      if t == 'and' then
        pos = pos + 1
      else
        local atom = parse_atom()
        if not atom then
          return nil
        end
        parts[#parts + 1] = atom
      end
    end
    if #parts == 0 then
      return nil
    end
    if #parts == 1 then
      return parts[1]
    end
    return function(card)
      local result = true
      for _, p in ipairs(parts) do
        local v = p(card)
        if v == false then
          return false
        elseif v == nil then
          result = nil
        end
      end
      return result
    end
  end

  parse_or = function()
    local parts = { parse_and() }
    if not parts[1] then
      return nil
    end
    while tokens[pos] == 'or' do
      pos = pos + 1
      local p = parse_and()
      if not p then
        return nil
      end
      parts[#parts + 1] = p
    end
    if #parts == 1 then
      return parts[1]
    end
    return function(card)
      local result = false
      for _, p in ipairs(parts) do
        local v = p(card)
        if v == true then
          return true
        elseif v == nil then
          result = nil
        end
      end
      return result
    end
  end

  local fn = parse_or()
  if not fn or pos <= #tokens then
    return nil
  end
  return fn
end

return M
