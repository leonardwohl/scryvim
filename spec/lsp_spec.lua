local helpers = require('helpers')

local LINES = {
  'Deck',
  '4 Lightning Bolt',
  '2 Counterspell',
  '1 Fire // Ice',
  '3 Island',
  '1 Wrath of God',
  '1 Delver of Secrets',
  '1 Not A Real Card',
  '',
  'Sideboard',
  '2 Jace, the Mind Sculptor',
}

local buf, client_id

-- Straight to the client, so methods the server doesn't advertise under the
-- current config (inlay hints) still reach it.
local function request(method, params)
  local res = vim.lsp.get_client_by_id(client_id):request_sync(method, params, 5000, buf)
  assert(res, 'no response to ' .. method)
  assert(not res.err, vim.inspect(res.err))
  return res.result
end

local function doc()
  return { uri = vim.uri_from_bufnr(buf) }
end

local function pos(line, character)
  return { textDocument = doc(), position = { line = line, character = character } }
end

describe('lsp', function()
  setup(function()
    helpers.block_network()
    helpers.load_fixture()
    buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. '.deck')
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, LINES)
    client_id = assert(vim.lsp.start({
      name = 'scryvim',
      cmd = function(dispatchers)
        return require('scryvim.lsp').create(dispatchers)
      end,
    }, { bufnr = buf }))
    assert(vim.wait(5000, function()
      local client = vim.lsp.get_client_by_id(client_id)
      return client ~= nil and client.initialized == true
    end))
  end)

  teardown(function()
    vim.lsp.stop_client(client_id, true)
  end)

  it('negotiates utf-8 positions', function()
    assert.are.equal('utf-8', vim.lsp.get_client_by_id(client_id).offset_encoding)
  end)

  it('completes card names with a textEdit over the name span', function()
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { '4 Lightn (M10) 146' })
    local result = request('textDocument/completion', pos(1, 7))
    assert.is_true(result.isIncomplete)
    local item = result.items[1]
    assert.are.equal('Lightning Bolt', item.label)
    assert.are.equal('{R} · Instant', item.detail)
    assert.are.equal('markdown', item.documentation.kind)
    assert.are.same({
      range = { start = { line = 1, character = 2 }, ['end'] = { line = 1, character = 8 } },
      newText = 'Lightning Bolt',
    }, item.textEdit)
    -- Cursor inside the set suffix: no completion.
    assert.are.same({}, request('textDocument/completion', pos(1, 12)).items)
    -- A count on its own is not a name yet.
    for _, text in ipairs({ '1', '12', '4x', 'SB: 2' }) do
      vim.api.nvim_buf_set_lines(buf, 1, 2, false, { text })
      assert.are.same({}, request('textDocument/completion', pos(1, #text)).items, text)
    end
    -- Once the count is followed by a space, the name completes.
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { '1 Lig' })
    assert.are.equal('Lightning Bolt', request('textDocument/completion', pos(1, 5)).items[1].label)
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { LINES[2] })
  end)

  it('completes the name before a trailing comment, and not inside it', function()
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { '4 Lightn // Burn it' })
    local item = request('textDocument/completion', pos(1, 5)).items[1]
    assert.are.equal('Lightning Bolt', item.label)
    assert.are.same({ start = { line = 1, character = 2 }, ['end'] = { line = 1, character = 8 } }, item.textEdit.range)
    assert.are.same({}, request('textDocument/completion', pos(1, 15)).items)
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { LINES[2] })
  end)

  it('knows a split card from a capitalized trailing comment', function()
    local parse = require('scryvim.parse')
    assert.are.equal('Fire // Ice', parse.parse('1 Fire // Ice // Flexible').name)
    assert.are.equal('Delver of Secrets', parse.parse('4 Delver of Secrets // Flip early').name)
    assert.are.equal(
      'Delver of Secrets // Insectile Aberration',
      parse.parse('4 Delver of Secrets // Insectile Aberration // Flip early').name
    )
  end)

  it('renders hover markdown', function()
    local result = request('textDocument/hover', pos(1, 5))
    assert.are.equal('markdown', result.contents.kind)
    local md = result.contents.value
    assert.truthy(md:find('**Lightning Bolt**  {R}', 1, true))
    assert.truthy(md:find('*Instant*', 1, true))
    assert.truthy(md:find('Lightning Bolt deals 3 damage to any target.', 1, true))
    assert.falsy(md:find('Scryfall', 1, true))
    assert.falsy(md:find('\n\n', 1, true))
  end)

  it('renders one hover block per face, with stats', function()
    local md = request('textDocument/hover', pos(6, 5)).contents.value
    assert.truthy(md:find('**Delver of Secrets**  {U}', 1, true))
    assert.truthy(md:find('**Insectile Aberration**', 1, true))
    assert.truthy(md:find('\n3/2', 1, true))
    assert.falsy(md:find('P/T', 1, true))
    md = request('textDocument/hover', pos(10, 5)).contents.value
    assert.truthy(md:find('Loyalty: 3', 1, true))
  end)

  it('returns no hover for unknown cards or non-card lines', function()
    assert.is_nil(request('textDocument/hover', pos(7, 5)))
    assert.is_nil(request('textDocument/hover', pos(0, 1)))
  end)

  it('shows mana costs as inlay hints, skipping lands and unknown cards', function()
    -- With colors on, scryvim.mana draws them instead.
    assert.is_false(vim.lsp.get_client_by_id(client_id).server_capabilities.inlayHintProvider)
    local hints = request('textDocument/inlayHint', {
      textDocument = doc(),
      range = { start = { line = 0, character = 0 }, ['end'] = { line = #LINES, character = 0 } },
    })
    local by_line = {}
    for _, h in ipairs(hints) do
      by_line[h.position.line] = h.label
      assert.is_true(h.paddingLeft)
      assert.are.equal(#LINES[h.position.line + 1], h.position.character)
    end
    assert.are.same({
      [1] = '{R}',
      [2] = '{U}{U}',
      [3] = '{1}{R} // {1}{U}',
      [5] = '{2}{W}{W}',
      [6] = '{U}',
      [10] = '{2}{U}{U}',
    }, by_line)
  end)

  it('offers a sort code action for the block under the cursor', function()
    local actions = request('textDocument/codeAction', {
      textDocument = doc(),
      range = { start = { line = 2, character = 0 }, ['end'] = { line = 2, character = 0 } },
      context = { diagnostics = {} },
    })
    assert.are.equal(1, #actions)
    assert.are.equal('Sort by mana value', actions[1].title)
    assert.are.equal('refactor.rewrite', actions[1].kind)
    vim.lsp.util.apply_workspace_edit(actions[1].edit, 'utf-8')
    assert.are.same({
      'Deck',
      '1 Delver of Secrets',
      '4 Lightning Bolt',
      '2 Counterspell',
      '1 Fire // Ice',
      '1 Wrath of God',
      '3 Island',
      '1 Not A Real Card',
      '',
      'Sideboard',
      '2 Jace, the Mind Sculptor',
    }, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, LINES)
  end)

  it('publishes unknown-card diagnostics', function()
    local ns_diags
    assert(
      vim.wait(3000, function()
        ns_diags = vim.diagnostic.get(buf)
        return #ns_diags == 1
      end),
      vim.inspect(vim.diagnostic.get(buf))
    )
    local d = ns_diags[1]
    assert.are.equal(7, d.lnum)
    assert.are.equal(2, d.col)
    assert.are.equal(#LINES[8], d.end_col)
    assert.are.equal(vim.diagnostic.severity.WARN, d.severity)
    assert.are.equal('Unknown card: Not A Real Card', d.message)
  end)
end)

describe('lsp while card data downloads', function()
  it('reports progress and explains empty hovers', function()
    helpers.block_network()
    local dir = helpers.load_fixture()
    local data = require('scryvim.data')
    data._reset()
    vim.g.scryvim = { cache_dir = dir, auto_download = false }
    local http = require('scryvim.http')
    local get_json, download = http.get_json, http.download
    local finish_download
    http.get_json = function(_, cb)
      cb(nil, { jsonl_download_uri = 'https://data.example/x.jsonl.gz', updated_at = 'u' })
    end
    http.download = function(_, path, cb)
      vim.uv.fs_copyfile(helpers.fixture, path)
      finish_download = cb
    end

    local progress, requests = {}, {}
    local server = require('scryvim.lsp').create({
      notification = function(method, params)
        if method == '$/progress' then
          progress[#progress + 1] = params.value.kind .. ':' .. (params.value.message or '')
        end
      end,
      server_request = function(method)
        requests[#requests + 1] = method
        return nil, vim.NIL
      end,
      on_exit = function() end,
      on_error = function() end,
    })
    local function call(method, params)
      local res
      server.request(method, params, function(_, r)
        res = { r }
      end)
      assert(vim.wait(2000, function()
        return res ~= nil
      end))
      return res[1]
    end
    server.notify('textDocument/didOpen', { textDocument = { uri = 'file:///x.deck', text = '4 Lightning Bolt\n' } })
    data.update({ force = true })
    assert(vim.wait(2000, function()
      return finish_download ~= nil
    end))
    local hover = call('textDocument/hover', {
      textDocument = { uri = 'file:///x.deck' },
      position = { line = 0, character = 3 },
    })
    assert.are.equal('*scryvim: downloading card data from scryfall…*', hover.contents.value)

    finish_download(nil)
    assert(
      vim.wait(5000, function()
        return data.ready() and progress[#progress] and progress[#progress]:find('^end') ~= nil
      end),
      vim.inspect(progress)
    )
    http.get_json, http.download = get_json, download
    server.terminate()

    assert.are.same({
      'begin:Checking Scryfall for new card data',
      'report:Downloading card data from Scryfall',
      'report:Building the card index',
      'report:Loading card data',
      'end:Card data ready',
    }, progress)
    assert.are.equal('window/workDoneProgress/create', requests[1])
  end)
end)

describe('lsp with type_colors', function()
  local tbuf, tclient

  setup(function()
    helpers.block_network()
    helpers.load_fixture()
    vim.g.scryvim = vim.tbl_extend('force', vim.g.scryvim, { type_colors = true })
    tbuf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(tbuf, vim.fn.tempname() .. '.deck')
    vim.bo[tbuf].filetype = 'deck'
    vim.api.nvim_buf_set_lines(tbuf, 0, -1, false, {
      'Deck',
      '4 Lightning Bolt',
      '1 Dryad Arbor (FUT) 174',
      '1 Not A Real Card',
      '1 Jace, the Mind Sculptor',
      '1 Delver of Secrets',
    })
    vim.api.nvim_set_current_buf(tbuf)
    tclient = assert(vim.lsp.start({
      name = 'scryvim-types',
      cmd = function(dispatchers)
        return require('scryvim.lsp').create(dispatchers)
      end,
    }, { bufnr = tbuf }))
    -- Let the server's own load of the cache finish before other specs
    -- swap the cache dir.
    assert(vim.wait(5000, function()
      local client = vim.lsp.get_client_by_id(tclient)
      return client ~= nil and client.initialized == true and require('scryvim.data').stage() == nil
    end))
  end)

  teardown(function()
    vim.lsp.stop_client(tclient, true)
    vim.g.scryvim = vim.tbl_extend('force', vim.g.scryvim, { type_colors = false })
  end)

  local function token_at(row, col)
    for _, t in ipairs(vim.lsp.semantic_tokens.get_at_pos(tbuf, row, col) or {}) do
      return t
    end
  end

  it('colors card names by card type', function()
    assert(vim.wait(5000, function()
      return token_at(1, 2) ~= nil
    end))
    local legend = vim.lsp.get_client_by_id(tclient).server_capabilities.semanticTokensProvider.legend
    assert.are.same(require('scryvim.types').TYPES, legend.tokenTypes)
    local function at(row, col)
      local t = token_at(row, col)
      return t and { t.type, t.start_col, t.end_col }
    end
    assert.are.same({ 'instant', 2, 16 }, at(1, 2))
    assert.are.same({ 'land', 2, 13 }, at(2, 5))
    assert.is_nil(at(2, 15)) -- set code
    assert.is_nil(at(3, 5)) -- unknown card
    assert.are.same({ 'planeswalker', 2, 25 }, at(4, 2))
    assert.are.same({ 'creature', 2, 19 }, at(5, 2))
    assert.is_nil(at(0, 1))
  end)
end)

-- From count lines to the cards they count (scryvim.matches), and back.
local COUNT_LINES = {
  'Deck',
  '// Instants (t:instant)',
  '// count cards',
  '4 Lightning Bolt',
  '2 Counterspell',
  '3 Island',
  '1 Wrath of God',
  '  1x lightning bolt',
  '// just a comment',
  '// count mana symbols',
  '',
  'Sideboard',
  '2 Counterspell',
}

describe('count locations over LSP', function()
  local count = require('scryvim.count')
  local http = require('scryvim.http')
  local orig = http.get_json
  local buf, client_id

  -- Scryfall stand-in for `t:instant`.
  local function serve()
    http.get_json = function(url, cb)
      local query = vim.uri_decode(url:match('q=(.*)$'))
      local found = {}
      for name in query:gmatch('!"(.-)"') do
        if name == 'Lightning Bolt' or name == 'Counterspell' then
          found[#found + 1] = { name = name }
        end
      end
      vim.schedule(function()
        cb(nil, { object = 'list', data = found })
      end)
    end
  end

  local function request(method, line, character)
    local res = vim.lsp.get_client_by_id(client_id):request_sync(method, {
      textDocument = { uri = vim.uri_from_bufnr(buf) },
      position = { line = line, character = character or 0 },
      context = { includeDeclaration = true },
    }, 5000, buf)
    assert(res, 'no response to ' .. method)
    return res.err, res.result
  end

  local function lines_of(result)
    return vim.tbl_map(function(loc)
      return loc.range.start.line
    end, result or {})
  end

  setup(function()
    helpers.block_network()
    helpers.load_fixture()
    buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, vim.fn.tempname() .. '.deck')
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, COUNT_LINES)
    client_id = assert(vim.lsp.start({
      name = 'scryvim-counts',
      cmd = function(dispatchers)
        return require('scryvim.lsp').create(dispatchers)
      end,
    }, { bufnr = buf }))
    assert(vim.wait(5000, function()
      local client = vim.lsp.get_client_by_id(client_id)
      return client ~= nil and client.initialized == true
    end))
  end)

  teardown(function()
    vim.lsp.get_client_by_id(client_id):stop(true)
  end)

  before_each(function()
    count._reset()
    serve()
  end)

  after_each(function()
    http.get_json = orig
  end)

  it('advertises definition, implementation and references', function()
    local caps = vim.lsp.get_client_by_id(client_id).server_capabilities
    assert.is_true(caps.definitionProvider)
    assert.is_true(caps.implementationProvider)
    assert.is_true(caps.referencesProvider)
  end)

  it('goes from a count line to the names of the cards it counts', function()
    for _, method in ipairs({ 'textDocument/definition', 'textDocument/implementation', 'textDocument/references' }) do
      local err, result = request(method, 1, 5)
      assert.is_nil(err, method)
      assert.are.same({ 3, 4, 7 }, lines_of(result), method)
    end
    local _, result = request('textDocument/definition', 1)
    assert.are.same({ start = { line = 7, character = 5 }, ['end'] = { line = 7, character = 19 } }, result[3].range)
    assert.are.equal(vim.uri_from_bufnr(buf), result[1].uri)
  end)

  it('goes from a count cards line to every main-deck card', function()
    local _, result = request('textDocument/definition', 2)
    assert.are.same({ 3, 4, 5, 6, 7 }, lines_of(result))
  end)

  it('has no definition elsewhere', function()
    local err, result = request('textDocument/definition', 3)
    assert.is_nil(err)
    assert.is_nil(result)
  end)

  it('finds the count lines that count a card, as its references', function()
    local _, result = request('textDocument/references', 4)
    assert.are.same({ 1, 2 }, lines_of(result))
    _, result = request('textDocument/references', 5)
    assert.are.same({ 2 }, lines_of(result))
  end)

  it('answers a failed count with an error', function()
    http.get_json = function(_, cb)
      vim.schedule(function()
        cb('HTTP 503')
      end)
    end
    -- A query the card data can't answer, so it goes to Scryfall.
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { '// Removal (otag:removal)' })
    local err = request('textDocument/definition', 1)
    vim.api.nvim_buf_set_lines(buf, 1, 2, false, { COUNT_LINES[2] })
    assert.truthy(err and err.message:find('HTTP 503', 1, true))
  end)
end)
