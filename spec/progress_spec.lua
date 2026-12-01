local progress = require('scryvim.progress')

describe('progress', function()
  local orig_echo, echoed

  before_each(function()
    orig_echo, echoed = progress._echo, {}
    progress._echo = function(msg)
      echoed[#echoed + 1] = msg
    end
  end)

  after_each(function()
    progress.stop()
    progress._echo = orig_echo
  end)

  it('spins until stopped, then clears the echo area', function()
    local stop = progress.start('searching')
    assert(vim.wait(1000, function()
      return #echoed >= 2
    end))
    assert.are.equal(progress.FRAMES[1] .. ' searching', echoed[1])
    assert.are.equal(progress.FRAMES[2] .. ' searching', echoed[2])
    stop()
    assert.are.equal('', echoed[#echoed])
    assert.is_false(progress.running())
    local n = #echoed
    vim.wait(300)
    assert.are.equal(n, #echoed)
  end)

  it('shows nothing for work that ends before the first frame', function()
    local stop = progress.start('searching')
    stop()
    vim.wait(200)
    assert.are.same({}, echoed)
  end)

  it('passes the elapsed time to a text function', function()
    local seen
    progress.start(function(elapsed)
      seen = elapsed
      return 'x'
    end)
    assert(vim.wait(1000, function()
      return seen ~= nil
    end))
    assert.is_true(seen >= 0)
  end)

  it('replaces a running spinner, and an old stop leaves the new one alone', function()
    local stop_a = progress.start('a')
    progress.start('b')
    stop_a()
    assert.is_true(progress.running())
    assert(vim.wait(1000, function()
      return #echoed >= 1
    end))
    assert.truthy(echoed[#echoed]:find('b$'))
  end)

  it('keeps to one line', function()
    progress.start(('x'):rep(vim.o.columns * 2))
    assert(vim.wait(1000, function()
      return #echoed >= 1
    end))
    assert.is_true(vim.fn.strdisplaywidth(echoed[1]) < vim.o.columns)
  end)
end)
