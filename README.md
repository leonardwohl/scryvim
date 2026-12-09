# scryvim

Build Magic: The Gathering decks in plain-text decklists in Neovim, backed by [Scryfall](https://scryfall.com) data.
<img width="1335" height="942" alt="scryvim editing a decklist, with the preview pane" src="https://github.com/user-attachments/assets/f2f27fda-7e93-4c69-a7fa-111408a38148" />

- **Completion** of card names, through LSP, so it works with any completion engine.
- **Mana costs** shown after each card, and **full card text** on hover (`K`), with any formats the card is banned or restricted in and whether it is a Commander Game Changer.
- **Search** Scryfall from a popup and insert the cards you pick.
- **Live counts** in the deck: `// Removal (otag:removal)` shows as `// [12] Removal (otag:removal)`.
- **Sort** by mana value, with lands after spells.
- **Preview pane** that follows the cursor and shows each card, as its image in kitty, Ghostty or rex, with its odds of being cast on curve, and optionally its oracle tags.
- **Statusline** text with the deck's size and mana symbols, plus a lualine component.
- **Deck pages**: a Markdown file of card images to commit next to the deck, so decks and their diffs read as cards on GitHub.

Card lookups use a local copy of Scryfall's card data, so nothing hits the network while you type. Only search and count lines ask Scryfall, and count lines answer the common query terms locally.
<img width="1335" height="942" alt="scryvim editing a decklist" src="https://github.com/user-attachments/assets/01ae9260-5b62-4604-876f-5303836203a8" />

<sub>Shown: [LazyVim](https://www.lazyvim.org) in [Ghostty](https://ghostty.org), with [catppuccin](https://github.com/catppuccin/nvim) (mocha), [VictorMono Nerd Font](https://www.nerdfonts.com/font-downloads), and `vim.g.scryvim = { type_colors = true, icons = true }`.</sub>

## Requirements

- Neovim 0.11+
- `curl` and `gzip`
- Optional: a [Nerd Font](https://www.nerdfonts.com) (v3.2+), for mana symbol icons
- Optional: [snacks.nvim](https://github.com/folke/snacks.nvim), [telescope.nvim](https://github.com/nvim-telescope/telescope.nvim) or [fzf-lua](https://github.com/ibhagwan/fzf-lua), if you'd rather search with a fuzzy picker

## Installation

[lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{ 'leonardwohl/scryvim', version = '*' }  -- latest release
-- or pin a release: { 'leonardwohl/scryvim', tag = 'v1.0.0' }
-- or track main:    { 'leonardwohl/scryvim' }
```

`vim.pack` (Neovim 0.12+):

```lua
vim.pack.add({ { src = 'https://github.com/leonardwohl/scryvim', version = vim.version.range('1') } })
-- or pin a release: version = 'v1.0.0'
```

[packer.nvim](https://github.com/wbthomason/packer.nvim):

```lua
use { 'leonardwohl/scryvim', tag = 'v1.0.0' }
```

[vim-plug](https://github.com/junegunn/vim-plug):

```vim
Plug 'leonardwohl/scryvim', { 'tag': 'v1.0.0' }
```

Or as a plain package:

```sh
git clone --branch v1.0.0 https://github.com/leonardwohl/scryvim ~/.local/share/nvim/site/pack/plugins/start/scryvim
nvim -c 'helptags ALL' -c q
```

Releases follow [semantic versioning](https://semver.org) and are tagged `vX.Y.Z`; see [Releases](https://github.com/leonardwohl/scryvim/releases) for what changed.

No `setup()` call is needed, and startup cost is tiny, so don't lazy-load it on `ft = 'deck'`: the plugin itself is what gives `.deck` files that filetype.

Open a `.dec` or `.deck` file (or run `:set ft=deck` in any buffer). The first time, scryvim downloads Scryfall's card data, then refreshes it weekly in the background. Run `:checkhealth scryvim` if something seems off.

## Usage

A decklist is one card per line, with optional sections and comments:

```
Deck
4 Lightning Bolt
4x Counterspell (M10) 146 // hold up on their turn
20 Island

// Removal (otag:removal)
// Red sources (produces:r)
// count mana symbols
// count cards

Sideboard
SB: 2 Duress
```

A comment can also follow a card, after `//` or `#`: `4 Delver of Secrets // flip early`. Split and double-faced names like `Fire // Ice` still read as one card (see `:h scryvim-format`).

### Commands

| Command                         | What it does                                                 |
| ------------------------------- | ------------------------------------------------------------ |
| `:Scryvim search [query]`       | Search Scryfall and insert cards from the results            |
| `:[range]Scryvim sort`          | Sort by mana value: the block under the cursor, or the range |
| `:[range]Scryvim count <query>` | Count the cards matching a Scryfall query                    |
| `:[range]Scryvim mana`          | Count mana symbols in mana costs, by color                   |
| `:Scryvim matches`              | Pop up the cards the count line under the cursor counts      |
| `:Scryvim pane`                 | Toggle the preview pane                                      |
| `:Scryvim open`                 | Open the card under the cursor on Scryfall in the browser    |
| `:Scryvim printing`             | Pick a printing of the card under the cursor                 |
| `:Scryvim render [file ...]`    | Write a Markdown page of card images for the deck            |
| `:Scryvim update`               | Refresh the card data and oracle tags now                    |
| `:Scryvim info`                 | Card count and cache age                                     |

Without a range, `count` and `mana` cover the whole deck except the sideboard and maybeboard.

There are no default keymaps. Map the `<Plug>` ones if you like:

```lua
vim.keymap.set('n', '<leader>ms', '<Plug>(scryvim-search)')
vim.keymap.set({ 'n', 'x' }, '<leader>mo', '<Plug>(scryvim-sort)')
vim.keymap.set('n', '<leader>mp', '<Plug>(scryvim-pane)')
vim.keymap.set('n', '<leader>mf', '<Plug>(scryvim-open)')
vim.keymap.set('n', '<leader>mP', '<Plug>(scryvim-printing)')
vim.keymap.set('n', '<leader>mm', '<Plug>(scryvim-matches)')
```

`:Scryvim open` opens the card on the line on Scryfall with `vim.ui.open()`: the exact printing for `(M10) 146`, a search in that set for `[M10]`, and otherwise a search for the exact name (`!"Lightning Bolt"`). Over SSH a browser on the remote host wouldn't reach you, so it copies the link to your local clipboard instead, through your terminal (OSC 52). Set `open = 'browser'` or `open = 'copy'` to always do one or the other.

### Search

The results popup is a normal buffer: move with `j`/`k` or any motion, search with `/`, mark cards with `<Tab>` (or a visual selection), add them with `<CR>`, close with `q`. Cards already in the deck show how many copies it has (`4x`), and adding one bumps its count. Set `picker = 'auto'` to use your fuzzy picker instead.

While a search runs, a spinner in the echo area shows how long it has taken, or counts down the wait after Scryfall's rate limit was hit. Searches go ahead of count lines still waiting their turn with Scryfall.

### Count lines

Comment lines that end in a Scryfall query in parentheses show a live total, so they read like section headers. The total shows in brackets in front of the label (as virtual text, so the file isn't changed), where a long query can't push it out of view:

```
// [12] Removal (otag:removal)
# [40] Red sources (produces:r)
// [9] Cheap spells ((t:instant or t:sorcery) mv<=2)
```

`//` and `#` both work. The query needs at least one Scryfall keyword or operator (`:`, `=`, `<`, `>`, `!`), so a comment like `// cut these (too slow)` stays a plain comment. Two special lines need no query:

- `// count mana symbols` shows `{W} 12  {R} 23.5  {C} 2`. Hybrid symbols count half for each color, and Phyrexian symbols count half.
- `// count cards` shows `60 cards  24 lands  36 nonlands`.

Counts leave out the sideboard and maybeboard. With the cursor on a count line, `:Scryvim sort` gathers the cards it counts under it.

Common query terms are answered from the local card data, with no request to Scryfall: `t:`, `o:`, `fo:`, `kw:`, `mv`/`cmc`, `pow`, `tou`, `loy`, `c:` and `id:`, with `or`, parentheses and `-`. Other terms, like `otag:` or `f:`, go to Scryfall (at most one search every 0.6 s), but only for the cards the rest of the query doesn't settle: `t:land otag:fetchland` only sends the lands. Each count shows as soon as it's ready, and the line under the cursor goes first.

Count lines work like definitions in a language server. On a count line (or `// count cards`), go to definition (`gd` or `vim.lsp.buf.definition()`), implementation or references (`grr`) lists the lines of the cards it counts, in your quickfix list or picker, and jumps straight there when there's only one. Going the other way, references on a card line lists the count lines that count it.

`:Scryvim matches` on a count line opens a popup like search's: the counted cards with their quantities, a preview of the card under the cursor, and `<CR>` to jump to that card's line (`<C-o>` comes back).

### Preview pane

Decklists are tall and narrow, so a pane on the right follows the cursor. On a card it shows the full card, its odds of being cast on curve, on the play and on the draw, and, if you turn them on, its Scryfall oracle tags (the `otag:` names, handy for writing count lines). On a count line it lists the cards counted, and on `// count mana symbols` each color's share.

It opens on its own when the editor is at least 100 columns wide, and closes when it gets narrower. Set `pane = { auto_open = false }` to only open it with `:Scryvim pane`.

In a terminal that can show images, the pane shows the card's image instead of its text, with both faces side by side for a double-faced card. Bans, the on-curve odds and the tags, which the image doesn't show, stay below it. This works in kitty, Ghostty and terminals built on Ghostty such as rex, which draw images with the Kitty graphics protocol's Unicode placeholders. Images also need `termguicolors`, and inside tmux, `set -g allow-passthrough on`. Each card's image downloads from Scryfall the first time the pane shows it, about 0.5 MB, and is kept in the cache, which holds at most 200 MB. The pane shows the text until the image arrives. The built-in search popup and the printing picker show the card under the cursor as its image too, the printing picker with that printing's own art; fuzzy pickers keep the text. Images are on by default in terminals scryvim recognizes. Set `pane = { images = true }` to turn them on in another terminal that supports placeholders, or `false` to keep the text.

Oracle tags are off by default. Scryfall's card data has no tags, so they come from a separate tag list (about 23 MB) that Scryfall doesn't document as a public API. Set `pane = { tags = true }` to show them: the first card the pane shows then downloads the list, and it refreshes once a week like the card data.

The on-curve odds follow Frank Karsten's hypergeometric model, without mulligans. Sources are lands, plus mana creatures and rocks that cost less than the card. A dual land counts for either color but pays only one symbol, and fetch lands count as every color.

### Statusline

Show `60 cards  {W} 12  {R} 23.5` in deck windows, with no count line needed:

```lua
-- lualine.nvim
require('lualine').setup({ sections = { lualine_x = { 'scryvim', 'filetype' } } })

-- or any statusline / winbar
vim.o.statusline = "%f %m%=%{%v:lua.require'scryvim'.statusline()%} %l:%c"
```

Options such as `{ 'scryvim', lands = true }` are in `:h scryvim-statusline`.

### Deck pages

`:Scryvim render` writes a Markdown page of the deck next to it, named after it (`burn.deck` becomes `burn.md`). Each section and each comment above cards becomes a heading with its card total, and the cards under it a grid of card images with their counts. Commit the page with the deck: GitHub shows the deck as cards, and in a pull request the page's diff has a line for each card that changed. See [`examples/`](examples) for a rendered deck.

Images link to Scryfall's image server instead of being saved in the repo, and rendering an unchanged deck gives the same file, so the page only changes when the deck does. Cards show Scryfall's default printing, or the one on the line: `4 Lightning Bolt (M10) 146` shows that exact card, and `[M10]` one from that set. `:Scryvim printing` lists a card's printings, newest first, in your picker, and sets the line to the one you pick. Printings are looked up on Scryfall once and saved. Set `render = { on_save = true }` to update the page whenever you save the deck.

It also runs headless, for scripts and git hooks. It waits for the card data, renders, and exits with status 1 if something failed:

```sh
nvim --headless -c 'Scryvim render decks/*.deck'
# or fail when a page is out of date, without writing it
nvim --headless -c 'Scryvim render --check decks/*.deck'
```

`:h scryvim-render-headless` has a pre-commit hook that renders the decks being committed.

## Configuration

Everything works without configuration. To change something, set `vim.g.scryvim` before the plugin loads, or call `require('scryvim').setup(opts)`. With lazy.nvim, `opts = { ... }` does the latter. The defaults:

```lua
{
  extensions    = { 'dec', 'deck' },  -- file extensions that get the deck filetype
  auto_download = true,               -- download card data on first use
  max_age_days  = 7,                  -- refresh card data in the background after this
  inlay_hints   = true,               -- mana costs after card lines
  colors        = true,               -- color mana symbols, from your colorscheme
  type_colors   = false,              -- color card names by card type
  icons         = false,              -- Nerd Font mana icons; true, or a table of overrides
  diagnostics   = true,               -- flag unknown card names
  counts        = true,               -- live totals on count lines
  picker        = 'buffer',           -- 'auto' | 'snacks' | 'telescope' | 'fzf_lua' | 'select'
  open          = 'auto',             -- :Scryvim open: 'browser', or 'copy' the link; 'auto' copies over SSH
  search        = { max_pages = 3, prefill = true }, -- 175 cards per page; prompt starts with your last search
  hover         = { max_width = 60 }, -- 0 for no limit
  pane          = { width = 50, auto_open = true, min_columns = 100, tags = false, images = 'auto' },
  render        = { on_save = false, columns = 5, width = 140 }, -- deck pages
  cache_dir     = vim.fn.stdpath('cache') .. '/scryvim',
}
```

For example, with lazy.nvim:

```lua
{ 'leonardwohl/scryvim', opts = { icons = true, type_colors = true } }
```

`:h scryvim` has the full reference, including the highlight groups (`:h scryvim-colors`) and icon overrides (`:h scryvim-icons`).

## Development

Tests use [busted](https://lunarmodules.github.io/busted/) run by Neovim via [nlua](https://github.com/mfussenegger/nlua):

```sh
luarocks install busted
luarocks install nlua
make test    # busted
make lint    # stylua --check
```

Two opt-in suites run in CI:

- `SCRYVIM_TEST_PLUGINS=<dir>` drives the real snacks.nvim, telescope.nvim and fzf-lua pickers and the lualine.nvim component. `<dir>` holds checkouts of those four plus plenary.nvim, and `fzf` must be on `$PATH`.
- `SCRYVIM_LIVE=1 busted spec/live_spec.lua` talks to the real Scryfall API and downloads the full Oracle Cards file once.

## License

[MIT](LICENSE)

scryvim is unofficial Fan Content. It is not produced by or endorsed by Scryfall or Wizards of the Coast. Card data is provided by Scryfall's API and bulk data.
