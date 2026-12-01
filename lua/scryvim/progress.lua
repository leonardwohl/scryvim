--- A one-line spinner in the echo area for work that takes a while, such as
--- a Scryfall search: `⠹ scryvim: searching Scryfall for t:instant… 4s`.
--- One shows at a time; starting another replaces it.
local M = {}

M.FRAMES = { '⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏' }
M.INTERVAL_MS = 120

-- The running spinner: { timer, text, started, frame, shown }.
local current = nil

--- Overridable for tests.
function M._echo(msg)
  vim.api.nvim_echo({ { msg, 'ModeMsg' } }, false, {})
end

-- Not while the command line or a prompt owns the echo area: the default
-- `vim.ui.input()` reads from it.
local function can_echo()
  local mode = vim.api.nvim_get_mode()
  local m = mode.mode:sub(1, 1)
  return not mode.blocking and m ~= 'c' and m ~= 'r'
end

local function draw(p)
  if p ~= current or not can_echo() then
    return
  end
  p.frame = p.frame % #M.FRAMES + 1
  local msg = M.FRAMES[p.frame] .. ' ' .. p.text(vim.uv.now() - p.started)
  -- One line, so a narrow screen never gets a hit-enter prompt.
  local room = math.max(1, (vim.v.echospace or vim.o.columns) - 1)
  if vim.fn.strdisplaywidth(msg) > room then
    msg = vim.fn.strcharpart(msg, 0, room - 1) .. '…'
  end
  M._echo(msg)
  p.shown = true
end

--- Show a spinner with `text` until the returned function is called.
--- `text` is a string, or a function of the milliseconds since the start
--- that returns one, so it can change while the spinner runs.
---@param text string|fun(elapsed_ms: integer): string
---@return fun() stop clears the spinner; safe to call more than once
function M.start(text)
  M.stop()
  local p = {
    text = type(text) == 'function' and text or function()
      return text
    end,
    started = vim.uv.now(),
    frame = 0,
    timer = vim.uv.new_timer(),
  }
  current = p
  -- The first frame waits for the caller to return, so work that finishes
  -- at once (a cached search) never flashes a spinner.
  p.timer:start(
    0,
    M.INTERVAL_MS,
    vim.schedule_wrap(function()
      draw(p)
    end)
  )
  return function()
    if current == p then
      M.stop()
    end
  end
end

--- Clear the running spinner, if any.
function M.stop()
  local p = current
  if not p then
    return
  end
  current = nil
  p.timer:stop()
  p.timer:close()
  if p.shown and can_echo() then
    M._echo('')
  end
end

--- Whether a spinner is running.
function M.running()
  return current ~= nil
end

return M
