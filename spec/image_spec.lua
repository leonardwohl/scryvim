local http = require('scryvim.http')
local image = require('scryvim.image')

describe('image', function()
  local send, ratio, download = image._send, image.cell_ratio, http.download
  local sent, dir

  local function png(bytes)
    local path = vim.fn.tempname() .. '.png'
    local f = assert(io.open(path, 'wb'))
    f:write(bytes or 'png')
    f:close()
    return path
  end

  before_each(function()
    dir = vim.fn.tempname()
    vim.g.scryvim = { cache_dir = dir, auto_download = true }
    image._reset()
    sent = {}
    image._send = function(data)
      sent[#sent + 1] = data
    end
    image.cell_ratio = function()
      return 0.5
    end
    http.download = function(url)
      error('unexpected download ' .. url)
    end
  end)

  after_each(function()
    image._send, image.cell_ratio, http.download = send, ratio, download
    vim.env.TMUX = nil
    image._reset()
  end)

  describe('faces', function()
    it('is the card image, or up to two face images, or nil', function()
      assert.are.same({ 'front/a/b/x.jpg' }, image.faces({ image = 'front/a/b/x.jpg' }))
      assert.are.same(
        { 'front/a/b/x.jpg', 'back/a/b/x.jpg' },
        image.faces({ card_faces = { { image = 'front/a/b/x.jpg' }, { image = 'back/a/b/x.jpg' }, { image = 'z' } } })
      )
      assert.is_nil(image.faces({ name = 'X' }))
      assert.is_nil(image.faces({ card_faces = { { name = 'A' }, { name = 'B' } } }))
    end)
  end)

  it('downloads the PNG version of an image path into the cache dir', function()
    assert.are.equal('https://cards.scryfall.io/png/front/6/d/abc.png', image.url('front/6/d/abc.jpg'))
    assert.are.equal(dir .. '/images/front-6-d-abc.png', image.file('front/6/d/abc.jpg'))
  end)

  describe('enabled', function()
    local tgc

    before_each(function()
      tgc = vim.o.termguicolors
    end)

    after_each(function()
      vim.o.termguicolors = tgc
    end)

    it('follows pane.images, and needs termguicolors', function()
      vim.o.termguicolors = true
      vim.g.scryvim = { cache_dir = dir, pane = { images = true } }
      assert.is_true(image.enabled())
      vim.g.scryvim = { cache_dir = dir, pane = { images = false } }
      assert.is_false(image.enabled())
      vim.o.termguicolors = false
      vim.g.scryvim = { cache_dir = dir, pane = { images = true } }
      assert.is_false(image.enabled())
    end)

    it('is off on auto without a UI to draw in', function()
      vim.o.termguicolors = true
      vim.g.scryvim = { cache_dir = dir, pane = { images = 'auto' } }
      assert.is_false(image.enabled())
    end)

    it('rejects other values', function()
      vim.g.scryvim = { cache_dir = dir, pane = { images = 'yes' } }
      assert.has_error(function()
        image.enabled()
      end)
    end)
  end)

  describe('get', function()
    local card = { card_faces = { { image = 'front/a/b/x.jpg' }, { image = 'back/a/b/x.jpg' } } }

    it('downloads missing faces, then tells subscribers and returns the files', function()
      local calls = {}
      http.download = function(url, path, cb, opts)
        calls[#calls + 1] = { url = url, path = path, cb = cb, wanted = opts.wanted }
      end
      local fired = 0
      local unsubscribe = image.on_ready(function()
        fired = fired + 1
      end)
      assert.are.same({ nil, nil }, { image.get(card) })
      image.get(card)
      assert.are.equal(2, #calls, 'one download per face, however often asked')
      assert.are.equal('https://cards.scryfall.io/png/back/a/b/x.png', calls[2].url)
      for _, c in ipairs(calls) do
        assert.is_true(c.wanted())
        vim.fn.writefile({ 'png' }, c.path)
        c.cb(nil)
      end
      unsubscribe()
      assert.are.equal(2, fired)
      assert.are.same({ image.file('front/a/b/x.jpg'), image.file('back/a/b/x.jpg') }, image.get(card))
    end)

    it('drops queued downloads of cards no longer shown', function()
      local calls = {}
      http.download = function(url, path, cb, opts)
        calls[#calls + 1] = { cb = cb, wanted = opts.wanted }
      end
      image.get({ image = 'front/a/b/one.jpg' })
      image.get({ image = 'front/a/b/two.jpg' })
      assert.is_false(calls[1].wanted())
      calls[1].cb(http.DROPPED)
      -- Not marked failed: showing it again downloads it.
      image.get({ image = 'front/a/b/one.jpg' })
      assert.are.equal(3, #calls)
    end)

    it("keeps each owner's queued downloads apart", function()
      local calls = {}
      http.download = function(url, path, cb, opts)
        calls[#calls + 1] = { cb = cb, wanted = opts.wanted }
      end
      image.get({ image = 'front/a/b/one.jpg' }, 'picker')
      image.get({ image = 'front/a/b/two.jpg' })
      assert.is_true(calls[1].wanted(), 'the pane moving on keeps the picker card')
      image.get({ image = 'front/a/b/three.jpg' }, 'picker')
      assert.is_false(calls[1].wanted())
      assert.is_true(calls[2].wanted())
      image.release('picker')
      assert.is_false(calls[3].wanted(), 'a closed picker wants nothing')
    end)

    it('remembers a failed download instead of retrying', function()
      local n = 0
      http.download = function(_, _, cb)
        n = n + 1
        cb('HTTP 404')
      end
      image.get({ image = 'front/a/b/x.jpg' })
      assert.are.same({ nil, 'HTTP 404' }, { image.get({ image = 'front/a/b/x.jpg' }) })
      assert.are.equal(1, n)
    end)

    it('downloads nothing with auto_download off', function()
      vim.g.scryvim = { cache_dir = dir, auto_download = false }
      assert.are.same({ nil, 'not downloaded' }, { image.get({ image = 'front/a/b/x.jpg' }) })
    end)

    it('is nil with an error for a card without an image', function()
      assert.are.same({ nil, 'no image' }, { image.get({ name = 'X' }) })
    end)
  end)

  describe('card', function()
    it('is the image and the bans, or nil while downloading', function()
      local file = png()
      local get = image.get
      local ready = false
      image.get = function(_, owner)
        assert.are.equal('picker', owner)
        return ready and { file } or nil
      end
      local card = { image = 'x.jpg', legalities = { modern = 'banned' } }
      assert.is_nil(image.card(card, { width = 4, height = 40 }, 'picker'))
      ready = true
      local lines, hls = image.card(card, { width = 4, height = 40 }, 'picker')
      image.get = get
      assert.are.equal(5, #lines)
      assert.are.equal('', lines[4])
      assert.matches('Banned', lines[5])
      assert.are.equal(3, #hls)
    end)

    it('may take all of the height', function()
      local file = png()
      local get = image.get
      image.get = function()
        return { file }
      end
      local lines = image.card({ image = 'x.jpg' }, { width = 100, height = 20, max = 1 })
      image.get = get
      assert.are.equal(20, #lines)
    end)
  end)

  describe('size', function()
    it('fills the width when the image fits in the height', function()
      -- 20 columns at a 1:2 cell are 20 * 1.396 / 2 = 14 rows.
      assert.are.same({ 20, 14 }, { image.size(1, 20, 40) })
    end)

    it('narrows the image to keep it to part of the height', function()
      local cols, rows = image.size(1, 100, 40)
      assert.is_true(rows <= 40 * image.MAX_HEIGHT)
      assert.is_true(cols < 100)
    end)

    it('splits the width between faces', function()
      assert.are.same({ 24, 17 }, { image.size(2, 49, 40) })
    end)
  end)

  describe('placeholders', function()
    it('sends the image once and draws a grid of placeholder cells', function()
      local file = png()
      local lines, hls = image.placeholders({ file }, 4, 40)
      assert.are.equal(1, #sent)
      local id = sent[1]:match('i=(%d+)')
      assert.are.equal(
        '\27_Ga=t,f=100,t=d,i='
          .. id
          .. ',q=2,m=0;'
          .. vim.base64.encode('png')
          .. '\27\\'
          .. '\27_Ga=p,U=1,i='
          .. id
          .. ',c=4,r=3,q=2\27\\',
        sent[1]
      )
      assert.are.equal(3, #lines)
      local d = vim.fn.nr2char
      local P = image.PLACEHOLDER
      -- Row 2, column 3: the second and third diacritics.
      assert.are.equal(P .. d(0x030D) .. d(0x030E), vim.fn.strcharpart(lines[2], 6, 3))
      assert.are.same({ 0, 0, #lines[1], ('ScryvimImage%06X'):format(tonumber(id)) }, hls[1])
      assert.are.equal(tonumber(id), vim.api.nvim_get_hl(0, { name = hls[1][4] }).fg)

      image.placeholders({ file }, 4, 40)
      assert.are.equal(1, #sent, 'nothing to send at the same size')
      image.placeholders({ file }, 6, 40)
      assert.are.equal(
        '\27_Ga=d,d=i,i=' .. id .. ',q=2\27\\' .. '\27_Ga=p,U=1,i=' .. id .. ',c=6,r=4,q=2\27\\',
        sent[2]
      )
    end)

    it('puts two faces side by side with their own ids', function()
      local lines, hls = image.placeholders({ png(), png() }, 9, 40)
      -- Two 4-column images and a column between them.
      assert.are.equal(9, vim.fn.strwidth(lines[1]))
      assert.are.equal(' ', vim.fn.strcharpart(lines[1], 12, 1))
      assert.are.equal(2 * 3, #hls)
      assert.are_not.equal(hls[1][4], hls[2][4])
      assert.are.equal(hls[1][3] + 1, hls[2][2])
    end)

    it('splits the data into chunks', function()
      image.placeholders({ png(('x'):rep(4000)) }, 4, 40)
      local n = select(2, sent[1]:gsub('\27_G', ''))
      -- 5336 base64 bytes are two chunks, then the placement.
      assert.are.equal(3, n)
      assert.truthy(sent[1]:find(',m=1;', 1, true))
      assert.truthy(sent[1]:find('\27_Gm=0;', 1, true))
    end)

    it('wraps commands for tmux passthrough', function()
      vim.env.TMUX = '/tmp/tmux-1000/default,1,0'
      image.placeholders({ png() }, 4, 40)
      assert.are.equal('\27Ptmux;\27\27_Ga=t', sent[1]:sub(1, 14))
      assert.truthy(sent[1]:find('\27\27\\\27\\', 1, true))
    end)

    it('deletes the least recently used images from the terminal past KEEP', function()
      local keep = image.KEEP
      image.KEEP = 1
      local a, b = png(), png()
      image.placeholders({ a }, 4, 40)
      local id = sent[1]:match('i=(%d+)')
      image.placeholders({ b }, 4, 40)
      image.KEEP = keep
      assert.truthy(sent[2]:find('\27_Ga=d,d=I,i=' .. id .. ',q=2\27\\', 1, true))
      -- Shown again, it is sent again.
      image.placeholders({ a }, 4, 40)
      assert.truthy(sent[3]:find('a=t,', 1, true))
    end)

    it('keeps the images another owner shows', function()
      local keep = image.KEEP
      image.KEEP = 1
      local a, b, c = png(), png(), png()
      image.placeholders({ a }, 4, 40)
      local id = sent[1]:match('i=(%d+)')
      image.placeholders({ b }, 4, 40, 'picker')
      image.placeholders({ c }, 4, 40, 'picker')
      image.KEEP = keep
      local all = table.concat(sent)
      assert.is_nil(all:find('a=d,d=I,i=' .. id .. ',', 1, true), "the pane's image stays")
      local b_id = sent[2]:match('i=(%d+)')
      assert.truthy(all:find('a=d,d=I,i=' .. b_id .. ',', 1, true))
    end)

    it('is nil when a file is gone', function()
      assert.is_nil(image.placeholders({ dir .. '/missing.png' }, 4, 40))
    end)
  end)
end)
