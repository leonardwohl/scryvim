--- Pure decklist line parser. No Neovim state.
local M = {}

local SECTIONS = {
  deck = true,
  sideboard = true,
  commander = true,
  companion = true,
  maybeboard = true,
}

-- Answers whether a name is a known card: true, false, or nil when card
-- data isn't loaded. Set by the card store (see `set_known`).
local known

--- Let `card` check names against the card data when it splits off a
--- trailing `//` comment. `fn(name)` returns true or false, or nil while
--- no card data is loaded.
---@param fn fun(name: string): boolean|nil
function M.set_known(fn)
  known = fn
end

-- The name and where it ends, for the card text in `line` from byte `pos`
-- through byte `stop`, and where the set code starts, if there is one.
local function split_name(line, pos, stop)
  -- Last non-whitespace byte of the card text.
  local body_end = #(line:sub(1, stop):match('^(.-)%s*$'))
  local body = line:sub(1, body_end)
  local set_start = body:match('()%s+%([^()]*%).*$', pos) or body:match('()%s+%[[^%[%]]*%].*$', pos)
  local name_end = set_start and set_start - 1 or math.max(body_end, pos - 1)
  return line:sub(pos, name_end), name_end, set_start
end

-- Small words card names leave in lowercase: `Delver of Secrets`.
local MINOR = {}
for w in ('a an and as at by for from in into of on or the to upon with'):gmatch('%a+') do
  MINOR[w] = true
end

-- True when `text` (what follows a ` //`, up to any set code) reads like a
-- card face's name: it starts with a capital letter, and its other words
-- do too, except for small words like `of`.
local function looks_like_name(text)
  text = text:match('^[^(%[]*')
  if not text:match('^%u') then
    return false
  end
  for word in text:gmatch('%S+') do
    if word:match('^%l') and not MINOR[word] then
      return false
    end
  end
  return true
end

-- Where a trailing comment starts in `line` (the whitespace before its
-- marker), for a name starting at byte `pos`, or nil.
--
-- ` #` always starts one, and so does a ` //` after a set code. Before
-- that, ` //` is ambiguous: split and double-faced cards are written
-- `Fire // Ice`. With card data, the longest known name wins. Without it
-- (or for a name it doesn't know), ` //` followed by what reads like a
-- name (see `looks_like_name`) carries on the name, and anything else
-- starts the comment. While typing
-- (`allow_empty`), a ` //` with nothing after it yet carries on the name.
local function comment_start(line, pos, allow_empty)
  local hard = line:match('()%s+#', pos)
  local seps, i = {}, pos
  while true do
    local s, e = line:find('%s+//', i)
    if not s or (hard and s > hard) then
      break
    end
    if select(3, split_name(line, pos, s - 1)) then
      hard = s
      break
    end
    seps[#seps + 1] = { s = s, e = e }
    i = e + 1
  end
  if #seps == 0 then
    return hard
  end
  if known then
    local stops = {}
    for k, sep in ipairs(seps) do
      stops[k] = sep.s
    end
    stops[#stops + 1] = hard
    for k = #seps + 1, 1, -1 do
      local stop = stops[k]
      local found = known((split_name(line, pos, stop and stop - 1 or #line)))
      if found == nil then
        break
      elseif found then
        return stop
      end
    end
  end
  for k, sep in ipairs(seps) do
    local limit = seps[k + 1] and seps[k + 1].s - 1 or hard and hard - 1 or #line
    local rest = line:sub(sep.e + 1, limit):match('^%s*(.-)%s*$')
    local continues = looks_like_name(rest) or (allow_empty and rest == '' and not seps[k + 1] and not hard)
    if not continues then
      return sep.s
    end
  end
  return hard
end

--- Parse the card portion of a line.
---
--- Returns nil when there is no name, unless `allow_empty` is set (used by
--- completion while the user is still typing the name).
---
--- A trailing comment (`4 Delver of Secrets // flip early`, or ` # ...`)
--- is not part of the name or the set code: `comment` is its text and
--- `comment_range` its byte range, marker included.
---
--- Byte ranges are 0-based and end-exclusive.
---@param line string
---@param allow_empty? boolean
---@return table|nil
function M.card(line, allow_empty)
  local pos = line:match('^%s*()')
  pos = line:match('^[Ss][Bb]:%s*()', pos) or pos

  local count, count_range
  local cs, digits, ce, after = line:match('^()(%d+)()[xX]?%s+()', pos)
  if cs then
    count = tonumber(digits)
    count_range = { cs - 1, ce - 1 }
    pos = after
  end

  local cstart = comment_start(line, pos, allow_empty)
  local comment, comment_range
  if cstart then
    local ms, text = line:match('^%s+()[/#]/?%s*(.-)%s*$', cstart)
    comment = text
    comment_range = { ms - 1, #(line:match('^(.-)%s*$')) }
  end
  local set_start, name_end
  local name
  name, name_end, set_start = split_name(line, pos, cstart and cstart - 1 or #line)
  if name == '' and not allow_empty then
    return nil
  end

  -- `(M10) 146`, `(M10)` or `[M10]`: the set code, lowercased, and the
  -- collector number after it, if any. A `*F*` style marker after the
  -- code is not a number.
  local set, number
  local suffix = line:sub(name_end + 1, cstart and cstart - 1 or #line)
  local code, after = suffix:match('^%s+%(%s*([^()]-)%s*%)()')
  if not code then
    code, after = suffix:match('^%s+%[%s*([^%[%]]-)%s*%]()')
  end
  if code and code ~= '' then
    set = code:lower()
    number = suffix:match('^%s+([^%s%*]+)', after)
  end

  return {
    kind = 'card',
    count = count or 1,
    name = name,
    prefix = line:sub(1, pos - 1),
    suffix = line:sub(name_end + 1),
    has_set = set_start ~= nil,
    set = set,
    number = number,
    comment = comment,
    count_range = count_range,
    name_range = { pos - 1, name_end },
    comment_range = comment_range,
  }
end

local function trim(s)
  return s:match('^%s*(.-)%s*$')
end

--- A comment line, with `count` set for count lines: `'query'` (with
--- `query` and an optional `label`) for `// <label> (<query>)` or the older
--- `// count <label>: <query>`, `'mana'` for `// count mana symbols` and
--- `'cards'` for `// count cards`.
---
--- In the header form the query is the balanced parenthesized group that
--- ends the line, so it can hold parentheses of its own. It needs a
--- Scryfall operator (`:`, `=`, `<`, `>` or `!`), so a comment like
--- `// cut these (too slow)` stays a plain comment.
local function comment(rest)
  local label, q = nil, rest:match('^[Cc]ount:(.*)$')
  if not q then
    label, q = rest:match('^[Cc]ount%s([^:]*):(.*)$')
  end
  if not q then
    local l, group = rest:match('^(.-)%s*(%b())%s*$')
    if group and group:find('[:=<>!]') then
      label, q = l, group:sub(2, -2)
    end
  end
  q = q and trim(q)
  if q and q ~= '' then
    label = label and trim(label)
    return { kind = 'comment', count = 'query', query = q, label = label ~= '' and label or nil }
  end
  local words = trim(rest):lower()
  if words:match('^count%s+mana%s+symbols$') then
    return { kind = 'comment', count = 'mana' }
  elseif words:match('^count%s+cards$') then
    return { kind = 'comment', count = 'cards' }
  end
  return { kind = 'comment' }
end

--- Parse one decklist line into `card`, `section`, `comment` or `blank`.
--- Count lines are comments with a `count` field (see `comment` above).
---@param line string
---@return table
function M.parse(line)
  if line:match('^%s*$') then
    return { kind = 'blank' }
  end
  local rest = line:match('^%s*//%s*(.*)$') or line:match('^%s*#%s*(.*)$')
  if rest then
    return comment(rest)
  end
  local word = line:match('^%s*(%a+)%s*:?%s*$')
  if word and SECTIONS[word:lower()] then
    return { kind = 'section', name = word }
  end
  -- A bare `SB:` has no name; treat it as a section header.
  return M.card(line) or { kind = 'section', name = line:match('^%s*(.-)%s*$') }
end

--- Sections whose cards are outside the main deck.
M.SIDE_SECTIONS = { sideboard = true, maybeboard = true }

--- True for a card line marked `SB:` (a sideboard card outside a section).
---@param parsed table
---@return boolean
function M.is_sb(parsed)
  return parsed.kind == 'card' and parsed.prefix:match('^%s*[Ss][Bb]:') ~= nil
end

--- True for lines that separate sortable blocks.
function M.is_divider(parsed)
  return parsed.kind ~= 'card'
end

return M
