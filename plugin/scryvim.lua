if vim.g.loaded_scryvim then
  return
end
vim.g.loaded_scryvim = true

if vim.fn.has('nvim-0.11') ~= 1 then
  vim.notify('scryvim requires Neovim 0.11 or newer', vim.log.levels.WARN)
  return
end

local scryvim = require('scryvim')

local ok, err = pcall(scryvim.register_filetypes)
if not ok then
  vim.notify('scryvim: ' .. tostring(err), vim.log.levels.ERROR)
end

vim.api.nvim_create_user_command('Scryvim', scryvim.command, {
  nargs = '+',
  range = true,
  complete = scryvim.complete,
  desc = 'scryvim: search | sort | count | mana | matches | pane | open | printing | render | update | info',
})

vim.keymap.set('n', '<Plug>(scryvim-search)', function()
  scryvim.search()
end, { desc = 'scryvim: search Scryfall' })
vim.keymap.set('n', '<Plug>(scryvim-sort)', function()
  scryvim.sort()
end, { desc = 'scryvim: sort block by mana value' })
vim.keymap.set('x', '<Plug>(scryvim-sort)', function()
  local a, b = vim.fn.line('v'), vim.fn.line('.')
  vim.api.nvim_feedkeys(vim.keycode('<Esc>'), 'nx', false)
  scryvim.sort(0, math.min(a, b), math.max(a, b))
end, { desc = 'scryvim: sort selection by mana value' })
vim.keymap.set('n', '<Plug>(scryvim-matches)', function()
  scryvim.matches()
end, { desc = 'scryvim: list the cards a count line counts' })
vim.keymap.set('n', '<Plug>(scryvim-pane)', function()
  scryvim.pane()
end, { desc = 'scryvim: toggle the preview pane' })
vim.keymap.set('n', '<Plug>(scryvim-open)', function()
  scryvim.open()
end, { desc = 'scryvim: open the card on Scryfall' })
vim.keymap.set('n', '<Plug>(scryvim-printing)', function()
  scryvim.printing()
end, { desc = 'scryvim: pick a printing of the card' })

vim.lsp.config('scryvim', {
  cmd = function(dispatchers)
    return require('scryvim.lsp').create(dispatchers)
  end,
  filetypes = { 'deck' },
})
vim.lsp.enable('scryvim')

local group = vim.api.nvim_create_augroup('scryvim', { clear = true })

require('scryvim.colors').setup_highlights()
vim.api.nvim_create_autocmd('ColorScheme', {
  group = group,
  callback = function()
    require('scryvim.colors').setup_highlights()
  end,
})

-- Narrow hover windows opened from deck buffers and color their mana symbols.
vim.api.nvim_create_autocmd('FileType', {
  group = group,
  pattern = 'markdown',
  callback = function(args)
    local win = require('scryvim.hover').deck_float(args.buf)
    if not win then
      return
    end
    local cfg = require('scryvim.config').get()
    require('scryvim.hover').fit(win, cfg.hover.max_width)
    require('scryvim.colors').highlight_buf(args.buf, cfg.colors)
  end,
})

-- Live totals on `// <label> (<query>)`, `// count mana symbols` and
-- `// count cards` lines, and the preview pane with `pane.auto_open`.
vim.api.nvim_create_autocmd('FileType', {
  group = group,
  pattern = 'deck',
  callback = function(args)
    local cfg = require('scryvim.config').get()
    if cfg.counts then
      require('scryvim.tally').attach(args.buf)
    end
    if cfg.pane.auto_open then
      -- Once the deck is in its window, so the pane opens beside it.
      vim.schedule(function()
        if vim.api.nvim_get_current_buf() == args.buf then
          require('scryvim.pane').auto_open()
        end
      end)
    end
  end,
})

-- With `pane.auto_open`, close the pane when the editor gets narrower than
-- `pane.min_columns` and bring it back when it widens. Only once a deck has
-- loaded the pane module.
vim.api.nvim_create_autocmd({ 'VimResized', 'TabEnter' }, {
  group = group,
  callback = function()
    if package.loaded['scryvim.pane'] and require('scryvim.config').get().pane.auto_open then
      require('scryvim.pane').fit()
    end
  end,
})

-- With `render.on_save`, update a deck's Markdown page when it's saved.
vim.api.nvim_create_autocmd('BufWritePost', {
  group = group,
  callback = function(args)
    if vim.bo[args.buf].filetype == 'deck' and require('scryvim.config').get().render.on_save then
      require('scryvim').render_on_save(args.buf)
    end
  end,
})

vim.api.nvim_create_autocmd('LspAttach', {
  group = group,
  callback = function(args)
    local client = vim.lsp.get_client_by_id(args.data.client_id)
    local cfg = require('scryvim.config').get()
    if not (client and client.name == 'scryvim') then
      return
    end
    -- After the other LspAttach handlers have mapped their keys.
    vim.schedule(function()
      require('scryvim.matches').wrap_keys(args.buf)
    end)
    if not cfg.inlay_hints then
      return
    end
    -- Colored mana costs replace the single-color inlay hints.
    if cfg.colors then
      require('scryvim.mana').attach(args.buf)
    else
      vim.lsp.inlay_hint.enable(true, { bufnr = args.buf })
    end
  end,
})

vim.api.nvim_create_autocmd('LspDetach', {
  group = group,
  callback = function(args)
    local client = vim.lsp.get_client_by_id(args.data.client_id)
    if client and client.name == 'scryvim' then
      require('scryvim.mana').detach(args.buf)
    end
  end,
})
