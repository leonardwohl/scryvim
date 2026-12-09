local M = {}

function M.check()
  local h = vim.health
  h.start('scryvim')

  if vim.fn.has('nvim-0.11') == 1 then
    h.ok('Neovim ' .. tostring(vim.version()))
  else
    h.error('Neovim 0.11 or newer is required')
  end
  for _, exe in ipairs({ 'curl', 'gzip' }) do
    if vim.fn.executable(exe) == 1 then
      h.ok(exe .. ' found')
    else
      h.error(exe .. ' not found on $PATH')
    end
  end

  local ok, cfg = pcall(require('scryvim.config').get)
  if not ok then
    h.error('invalid configuration: ' .. tostring(cfg))
    return
  end

  local data = require('scryvim.data')
  local info = data.info()
  h.info('cache: ' .. info.cache_dir)
  if not pcall(vim.fn.mkdir, info.cache_dir, 'p') or vim.fn.filewritable(info.cache_dir) ~= 2 then
    h.error('cache directory is not writable', { 'Set `cache_dir` to a writable directory' })
  end
  if vim.uv.fs_stat(data.paths().cards) then
    h.ok(('card data present; %d cards loaded'):format(info.count))
  else
    h.warn('no card data yet', { 'Open a deck buffer or run :Scryvim update' })
  end
  h.info('data updated_at: ' .. (info.updated_at or 'unknown'))
  if info.age_days then
    local msg = ('cache age %.1f days (max_age_days = %d)'):format(info.age_days, cfg.max_age_days)
    if info.age_days > cfg.max_age_days then
      h.warn(msg)
    else
      h.ok(msg)
    end
  end
  if info.last_error then
    h.warn('last error: ' .. info.last_error)
  end

  if cfg.pane.tags then
    local tags = require('scryvim.tags').info()
    if tags.fetched_at then
      h.ok(('oracle tags present, fetched %.1f days ago'):format((os.time() - tags.fetched_at) / 86400))
    else
      h.info('no oracle tags yet; the preview pane downloads them for the first card it shows')
    end
    if tags.last_error then
      h.warn('oracle tags: ' .. tags.last_error)
    end
  end

  local image = require('scryvim.image')
  if cfg.pane.images == false then
    h.info('card images in the pane: off')
  elseif not vim.o.termguicolors then
    h.warn("card images in the pane need 'termguicolors'", { 'Set `vim.o.termguicolors = true`' })
  elseif image.enabled() then
    local info = image.info()
    h.ok(('card images in the pane: on (%d downloaded, %.1f MB)'):format(info.count, info.bytes / 1048576))
    if vim.env.TMUX then
      h.info('inside tmux, images need `set -g allow-passthrough on` in tmux.conf')
    end
  else
    h.info('card images in the pane: off, this terminal does not look like it supports them', {
      'Set `pane = { images = true }` if it supports kitty graphics with Unicode placeholders',
    })
  end

  local _, name = require('scryvim.picker').adapter(cfg.picker)
  h.info('picker adapter: ' .. name)
end

return M
