--- Card images for the preview pane, drawn with the Kitty graphics
--- protocol's Unicode placeholders.
---
--- Scryfall's PNG of a card is downloaded once into `images/` in the cache
--- dir and sent to the terminal as image data. The pane then shows it with
--- placeholder characters: to Neovim they are plain text, so the image
--- scrolls, wraps and closes with the pane like any other line. The
--- terminal finds the image by the placeholders' foreground color, which
--- holds its id, and the cell of the image by their diacritics.
---
--- Kitty, Ghostty and terminals built on libghostty, such as rex, support
--- placeholders. Inside tmux the data is wrapped for passthrough, which
--- needs `set -g allow-passthrough on`.
local config = require('scryvim.config')
local http = require('scryvim.http')
local render = require('scryvim.render')

local M = {}

--- Where a card's PNG is, after its image path with the `.jpg` swapped.
M.URL = 'https://cards.scryfall.io/png/'

--- Height over width of Scryfall's card PNGs (745 x 1040).
M.ASPECT = 1040 / 745

--- The most of the pane's height an image takes, so the text below it
--- still shows.
M.MAX_HEIGHT = 0.6

--- Columns between the two faces of a double-faced card.
M.GAP = 1

--- When the downloaded images pass this many bytes, the oldest go.
M.MAX_BYTES = 200 * 1024 * 1024

--- Images the terminal keeps; older ones are deleted from it and sent
--- again when shown again.
M.KEEP = 32

--- Base64 bytes per graphics command, as the protocol asks.
M.CHUNK = 4096

--- Terminals with placeholders, by `$TERM_PROGRAM` (lowercased).
M.TERMINALS = { kitty = true, ghostty = true, rex = true }

M.PLACEHOLDER = vim.fn.nr2char(0x10EEEE)

-- Row and column numbers: the combining marks of kitty's
-- rowcolumn-diacritics.txt, in order.
-- stylua: ignore
local DIACRITICS = {
  0x0305, 0x030D, 0x030E, 0x0310, 0x0312, 0x033D, 0x033E, 0x033F, 0x0346, 0x034A,
  0x034B, 0x034C, 0x0350, 0x0351, 0x0352, 0x0357, 0x035B, 0x0363, 0x0364, 0x0365,
  0x0366, 0x0367, 0x0368, 0x0369, 0x036A, 0x036B, 0x036C, 0x036D, 0x036E, 0x036F,
  0x0483, 0x0484, 0x0485, 0x0486, 0x0487, 0x0592, 0x0593, 0x0594, 0x0595, 0x0597,
  0x0598, 0x0599, 0x059C, 0x059D, 0x059E, 0x059F, 0x05A0, 0x05A1, 0x05A8, 0x05A9,
  0x05AB, 0x05AC, 0x05AF, 0x05C4, 0x0610, 0x0611, 0x0612, 0x0613, 0x0614, 0x0615,
  0x0616, 0x0617, 0x0657, 0x0658, 0x0659, 0x065A, 0x065B, 0x065D, 0x065E, 0x06D6,
  0x06D7, 0x06D8, 0x06D9, 0x06DA, 0x06DB, 0x06DC, 0x06DF, 0x06E0, 0x06E1, 0x06E2,
  0x06E4, 0x06E7, 0x06E8, 0x06EB, 0x06EC, 0x0730, 0x0732, 0x0733, 0x0735, 0x0736,
  0x073A, 0x073D, 0x073F, 0x0740, 0x0741, 0x0743, 0x0745, 0x0747, 0x0749, 0x074A,
  0x07EB, 0x07EC, 0x07ED, 0x07EE, 0x07EF, 0x07F0, 0x07F1, 0x07F3, 0x0816, 0x0817,
  0x0818, 0x0819, 0x081B, 0x081C, 0x081D, 0x081E, 0x081F, 0x0820, 0x0821, 0x0822,
  0x0823, 0x0825, 0x0826, 0x0827, 0x0829, 0x082A, 0x082B, 0x082C, 0x082D, 0x0951,
  0x0953, 0x0954, 0x0F82, 0x0F83, 0x0F86, 0x0F87, 0x135D, 0x135E, 0x135F, 0x17DD,
  0x193A, 0x1A17, 0x1A75, 0x1A76, 0x1A77, 0x1A78, 0x1A79, 0x1A7A, 0x1A7B, 0x1A7C,
  0x1B6B, 0x1B6D, 0x1B6E, 0x1B6F, 0x1B70, 0x1B71, 0x1B72, 0x1B73, 0x1CD0, 0x1CD1,
  0x1CD2, 0x1CDA, 0x1CDB, 0x1CE0, 0x1DC0, 0x1DC1, 0x1DC3, 0x1DC4, 0x1DC5, 0x1DC6,
  0x1DC7, 0x1DC8, 0x1DC9, 0x1DCB, 0x1DCC, 0x1DD1, 0x1DD2, 0x1DD3, 0x1DD4, 0x1DD5,
  0x1DD6, 0x1DD7, 0x1DD8, 0x1DD9, 0x1DDA, 0x1DDB, 0x1DDC, 0x1DDD, 0x1DDE, 0x1DDF,
  0x1DE0, 0x1DE1, 0x1DE2, 0x1DE3, 0x1DE4, 0x1DE5, 0x1DE6, 0x1DFE, 0x20D0, 0x20D1,
  0x20D4, 0x20D5, 0x20D6, 0x20D7, 0x20DB, 0x20DC, 0x20E1, 0x20E7, 0x20E9, 0x20F0,
  0x2CEF, 0x2CF0, 0x2CF1, 0x2DE0, 0x2DE1, 0x2DE2, 0x2DE3, 0x2DE4, 0x2DE5, 0x2DE6,
  0x2DE7, 0x2DE8, 0x2DE9, 0x2DEA, 0x2DEB, 0x2DEC, 0x2DED, 0x2DEE, 0x2DEF, 0x2DF0,
  0x2DF1, 0x2DF2, 0x2DF3, 0x2DF4, 0x2DF5, 0x2DF6, 0x2DF7, 0x2DF8, 0x2DF9, 0x2DFA,
  0x2DFB, 0x2DFC, 0x2DFD, 0x2DFE, 0x2DFF, 0xA66F, 0xA67C, 0xA67D, 0xA6F0, 0xA6F1,
  0xA8E0, 0xA8E1, 0xA8E2, 0xA8E3, 0xA8E4, 0xA8E5, 0xA8E6, 0xA8E7, 0xA8E8, 0xA8E9,
  0xA8EA, 0xA8EB, 0xA8EC, 0xA8ED, 0xA8EE, 0xA8EF, 0xA8F0, 0xA8F1, 0xAAB0, 0xAAB2,
  0xAAB3, 0xAAB7, 0xAAB8, 0xAABE, 0xAABF, 0xAAC1, 0xFE20, 0xFE21, 0xFE22, 0xFE23,
  0xFE24, 0xFE25, 0xFE26, 0x10A0F, 0x10A38, 0x1D185, 0x1D186, 0x1D187, 0x1D188, 0x1D189,
  0x1D1AA, 0x1D1AB, 0x1D1AC, 0x1D1AD, 0x1D242, 0x1D243, 0x1D244,}

--- Most rows or columns a placeholder image can have.
M.MAX_CELLS = #DIACRITICS

local marks = {}
for i, cp in ipairs(DIACRITICS) do
  marks[i] = vim.fn.nr2char(cp)
end

M.ns = vim.api.nvim_create_namespace('scryvim.image')

local state = {
  -- Image path -> true while downloading, or the error it failed with.
  loading = {},
  failed = {},
  -- Owner (the pane, a picker) -> image paths it wants now. Queued
  -- downloads no owner wants are dropped.
  wanted = {},
  -- Owner -> files it shows now, which are kept in the terminal.
  shown = {},
  subscribers = {},
  pruned = false,
  -- File -> { id, cols, rows, used } for images sent to the terminal.
  sent = {},
  used = 0,
}

--- Whether the terminal looks like it supports placeholders.
function M.supported()
  if #vim.api.nvim_list_uis() == 0 then
    return false
  end
  local env = vim.env
  if M.TERMINALS[(env.TERM_PROGRAM or ''):lower()] then
    return true
  end
  local term = env.TERM or ''
  return env.KITTY_WINDOW_ID ~= nil
    or env.GHOSTTY_RESOURCES_DIR ~= nil
    or term:find('kitty', 1, true) ~= nil
    or term:find('ghostty', 1, true) ~= nil
end

--- Whether the pane shows images: `pane.images` is true, or 'auto' in a
--- terminal that supports them. Needs 'termguicolors', since the image id
--- is a 24-bit color.
function M.enabled()
  local opt = config.get().pane.images
  if opt == false or not vim.o.termguicolors then
    return false
  end
  return opt == true or M.supported()
end

--- The image paths of `card` (see build.lua): its own, or up to two
--- faces' for a double-faced card. Nil when Scryfall has none.
---@param card table
---@return string[]|nil
function M.faces(card)
  if card.image then
    return { card.image }
  end
  local out = {}
  for _, face in ipairs(card.card_faces or {}) do
    if face.image and #out < 2 then
      out[#out + 1] = face.image
    end
  end
  return #out > 0 and out or nil
end

local function png(path)
  return (path:gsub('%.jpg$', '.png'))
end

function M.dir()
  return config.get().cache_dir .. '/images'
end

--- The downloaded PNG for an image path.
function M.file(path)
  return M.dir() .. '/' .. png(path):gsub('/', '-')
end

function M.url(path)
  return M.URL .. png(path)
end

--- Subscribe to downloads finishing. Returns an unsubscribe function.
function M.on_ready(fn)
  local key = {}
  state.subscribers[key] = fn
  return function()
    state.subscribers[key] = nil
  end
end

-- Delete the oldest images until they fit in three quarters of
-- `M.MAX_BYTES`. Showing an image touches it, so these are the ones shown
-- least recently.
local function prune()
  local dir = M.dir()
  local files, total = {}, 0
  for name, kind in vim.fs.dir(dir) do
    local stat = kind == 'file' and name:match('%.png$') and vim.uv.fs_stat(dir .. '/' .. name)
    if stat then
      files[#files + 1] = { path = dir .. '/' .. name, size = stat.size, mtime = stat.mtime.sec }
      total = total + stat.size
    end
  end
  if total <= M.MAX_BYTES then
    return
  end
  table.sort(files, function(a, b)
    return a.mtime < b.mtime
  end)
  for _, f in ipairs(files) do
    if total <= M.MAX_BYTES * 0.75 then
      break
    end
    os.remove(f.path)
    total = total - f.size
  end
end

local function fetch(path)
  if state.loading[path] then
    return
  end
  state.loading[path] = true
  vim.fn.mkdir(M.dir(), 'p')
  if not state.pruned then
    state.pruned = true
    prune()
  end
  local file = M.file(path)
  http.download(M.url(path), file .. '.part', function(err)
    state.loading[path] = nil
    if err == http.DROPPED then
      return
    end
    if err then
      state.failed[path] = err
    elseif not os.rename(file .. '.part', file) then
      state.failed[path] = 'could not save ' .. file
    end
    for _, fn in pairs(state.subscribers) do
      pcall(fn)
    end
  end, {
    wanted = function()
      for _, paths in pairs(state.wanted) do
        if paths[path] then
          return true
        end
      end
      return false
    end,
  })
end

--- The downloaded PNGs of `card`'s faces. Nil while they download, and
--- nil with an error when one can't be had. `owner` ('pane' by default)
--- names who shows it: each owner wants one card at a time, so asking
--- for another drops the owner's queued downloads of the last.
---@param card table
---@param owner? string
---@return string[]|nil files, string|nil err
function M.get(card, owner)
  owner = owner or 'pane'
  local faces = M.faces(card)
  state.wanted[owner] = {}
  if not faces then
    return nil, 'no image'
  end
  local files, missing = {}, false
  for _, path in ipairs(faces) do
    if state.failed[path] then
      return nil, state.failed[path]
    end
    state.wanted[owner][path] = true
    files[#files + 1] = M.file(path)
    if not vim.uv.fs_stat(files[#files]) then
      missing = true
    end
  end
  if missing then
    if not config.get().auto_download then
      return nil, 'not downloaded'
    end
    for _, path in ipairs(faces) do
      fetch(path)
    end
    return nil
  end
  return files
end

--- Overridable for tests: write `data` to the terminal.
function M._send(data)
  if vim.api.nvim_ui_send then
    vim.api.nvim_ui_send(data)
  else
    io.stdout:write(data)
  end
end

local function command(keys, payload)
  local s = '\27_G' .. keys .. (payload and (';' .. payload) or '') .. '\27\\'
  if vim.env.TMUX then
    s = '\27Ptmux;' .. s:gsub('\27', '\27\27') .. '\27\\'
  end
  return s
end

-- Image ids count up from a start that differs between Neovim processes,
-- so two in one terminal don't replace each other's images.
local next_id

--- A fresh image id. The high byte is never 0, which keeps it clear of
--- small ids other programs pick, and of 256-color foregrounds.
local function new_id()
  local taken = {}
  for _, s in pairs(state.sent) do
    taken[s.id] = true
  end
  next_id = next_id or (vim.uv.os_getpid() * 7919 + vim.uv.hrtime() / 1000)
  local id
  repeat
    next_id = next_id + 1
    id = 0x010000 + math.floor(next_id) % 0xFF0000
  until not taken[id]
  return id
end

-- Forget the least recently used images past `M.KEEP`, in the terminal too.
-- Images an owner shows now stay.
local function evict(out)
  local keep = {}
  for _, files in pairs(state.shown) do
    for _, file in ipairs(files) do
      keep[file] = true
    end
  end
  local list, total = {}, 0
  for file, s in pairs(state.sent) do
    total = total + 1
    if not keep[file] then
      list[#list + 1] = { file = file, used = s.used }
    end
  end
  if total <= M.KEEP then
    return
  end
  table.sort(list, function(a, b)
    return a.used < b.used
  end)
  for i = 1, math.min(#list, total - M.KEEP) do
    out[#out + 1] = command(('a=d,d=I,i=%d,q=2'):format(state.sent[list[i].file].id))
    state.sent[list[i].file] = nil
  end
end

--- Make sure the terminal has `file` with a placement of `cols` x `rows`
--- cells, sending what is missing. Returns the image id, or nil when the
--- file can't be read.
local function ensure(file, cols, rows)
  local out = {}
  local s = state.sent[file]
  if not s then
    local f = io.open(file, 'rb')
    if not f then
      return nil
    end
    local data = vim.base64.encode(f:read('*a'))
    f:close()
    s = { id = new_id() }
    for at = 1, #data, M.CHUNK do
      local more = at + M.CHUNK <= #data and 1 or 0
      local keys = at == 1 and ('a=t,f=100,t=d,i=%d,q=2,m=%d'):format(s.id, more) or ('m=%d'):format(more)
      out[#out + 1] = command(keys, data:sub(at, at + M.CHUNK - 1))
    end
    state.sent[file] = s
    vim.uv.fs_utime(file, nil, os.time())
  end
  state.used = state.used + 1
  s.used = state.used
  if s.cols ~= cols or s.rows ~= rows then
    -- One virtual placement per image, so the placeholders need no
    -- placement id: drop the old size before placing the new one.
    if s.cols then
      out[#out + 1] = command(('a=d,d=i,i=%d,q=2'):format(s.id))
    end
    out[#out + 1] = command(('a=p,U=1,i=%d,c=%d,r=%d,q=2'):format(s.id, cols, rows))
    s.cols, s.rows = cols, rows
  end
  evict(out)
  if #out > 0 then
    M._send(table.concat(out))
  end
  return s.id
end

-- Cell width over height, from the terminal's size in pixels when it
-- says, or a typical font's.
local cell_ratio
function M.cell_ratio()
  if cell_ratio then
    return cell_ratio
  end
  cell_ratio = 0.5
  pcall(function()
    local ffi = require('ffi')
    pcall(
      ffi.cdef,
      'typedef struct { unsigned short row, col, xpixel, ypixel; } scryvim_winsize; int ioctl(int, unsigned long, ...);'
    )
    local req = vim.fn.has('linux') == 1 and 0x5413 or 0x40087468
    local ws = ffi.new('scryvim_winsize')
    if ffi.C.ioctl(1, req, ws) == 0 and ws.col > 0 and ws.row > 0 and ws.xpixel > 0 and ws.ypixel > 0 then
      cell_ratio = (ws.xpixel / ws.col) / (ws.ypixel / ws.row)
    end
  end)
  return cell_ratio
end

--- Forget the measured cell size, after the font or window changes.
function M.resized()
  cell_ratio = nil
end

--- The size in cells of `n` images side by side in `width` x `height`
--- cells: as wide as fits, then narrowed until each is at most `max` of
--- the height (`M.MAX_HEIGHT` by default).
---@param max? number
---@return integer cols, integer rows of each image
function M.size(n, width, height, max)
  local per_col = M.ASPECT * M.cell_ratio()
  local cols = math.floor((width - M.GAP * (n - 1)) / n)
  cols = math.min(cols, M.MAX_CELLS)
  local max_rows = math.max(1, math.floor(height * (max or M.MAX_HEIGHT)))
  if cols * per_col > max_rows then
    cols = math.floor(max_rows / per_col)
  end
  local rows = math.min(M.MAX_CELLS, math.max(1, math.floor(cols * per_col + 0.5)))
  return math.max(1, cols), rows
end

local function group(id)
  local name = ('ScryvimImage%06X'):format(id)
  vim.api.nvim_set_hl(0, name, { fg = id, nocombine = true })
  return name
end

--- Placeholder lines showing `files` side by side in `width` x `height`
--- cells, sending the images to the terminal first. Returns the lines and
--- their highlights, `{ row, col, end_col, hl_group }` with 0-based rows
--- and byte columns, or nil when a file can't be read. `owner` ('pane' by
--- default) is who shows them, which keeps them in the terminal while
--- other owners show others.
---@param files string[]
---@param width integer
---@param height integer
---@param owner? string
---@param max? number the most of the height an image takes (see `M.size`)
---@return string[]|nil lines, table[]|nil highlights
function M.placeholders(files, width, height, owner, max)
  state.shown[owner or 'pane'] = files
  local cols, rows = M.size(#files, width, height, max)
  local groups = {}
  for i, file in ipairs(files) do
    local id = ensure(file, cols, rows)
    if not id then
      return nil
    end
    groups[i] = group(id)
  end
  local lines, hls = {}, {}
  local gap = (' '):rep(M.GAP)
  for r = 1, rows do
    local cells = {}
    for c = 1, cols do
      cells[c] = M.PLACEHOLDER .. marks[r] .. marks[c]
    end
    local face = table.concat(cells)
    local parts, at = {}, 0
    for i in ipairs(files) do
      if i > 1 then
        parts[#parts + 1] = gap
        at = at + #gap
      end
      parts[#parts + 1] = face
      hls[#hls + 1] = { r - 1, at, at + #face, groups[i] }
      at = at + #face
    end
    lines[r] = table.concat(parts)
  end
  return lines, hls
end

--- `card` as its image for a window of `size` (`size.max` as `max` for
--- `M.size`), followed by the bans and
--- restrictions the image doesn't show: lines and their highlights (see
--- `M.placeholders`). Nil while the image downloads or when there is
--- none, so the card's text shows instead. `owner` as for `M.get`.
---@param card table
---@param size { width: integer, height: integer, max?: number }
---@param owner? string
---@return string[]|nil lines, table[]|nil highlights
function M.card(card, size, owner)
  local files = M.get(card, owner)
  if not files then
    return nil
  end
  local out, hls = M.placeholders(files, size.width, size.height, owner, size.max)
  if not out then
    return nil
  end
  local legality = render.legality(card)
  if legality then
    vim.list_extend(out, { '', legality })
  end
  return out, hls
end

--- Stop keeping what `owner` showed, once it closes, and drop its queued
--- downloads.
function M.release(owner)
  state.shown[owner] = nil
  state.wanted[owner] = nil
end

--- Shift highlights from `M.placeholders` down by `n` rows, for lines put
--- below `n` others.
function M.shift(hls, n)
  local out = {}
  for i, h in ipairs(hls or {}) do
    out[i] = { h[1] + n, h[2], h[3], h[4] }
  end
  return out
end

--- Color placeholder lines in `buf` with the highlights from
--- `M.placeholders`.
function M.highlight(buf, hls)
  vim.api.nvim_buf_clear_namespace(buf, M.ns, 0, -1)
  for _, h in ipairs(hls or {}) do
    vim.api.nvim_buf_set_extmark(buf, M.ns, h[1], h[2], { end_col = h[3], hl_group = h[4], priority = 200 })
  end
end

function M.info()
  local n, bytes = 0, 0
  for name, kind in vim.fs.dir(M.dir()) do
    local stat = kind == 'file' and name:match('%.png$') and vim.uv.fs_stat(M.dir() .. '/' .. name)
    if stat then
      n, bytes = n + 1, bytes + stat.size
    end
  end
  return { count = n, bytes = bytes }
end

--- Test helper: forget all state.
function M._reset()
  state.loading, state.failed, state.wanted, state.shown = {}, {}, {}, {}
  state.pruned, state.sent, state.used = false, {}, 0
  cell_ratio = nil
end

return M
