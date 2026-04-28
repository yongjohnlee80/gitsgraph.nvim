# gitsgraph.nvim

Multi-repo git-graph dashboard for Neovim. Wraps
[`isakbm/gitgraph.nvim`](https://github.com/isakbm/gitgraph.nvim) and adds
a numbered repo picker on the left so you can flip through every working
tree under your `cwd` without leaving the buffer.

Designed for the case where one root directory holds many checkouts —
classic monorepo-of-repos, or a bare-repo + worktrees layout — and you
want one place to see every project's history side-by-side.

```
┌────────────────┬───────────────────────────────────────────────┐
│  Repos (3)     │ * a1b2c3d feat: add auth   johno  2h          │
│ ▶ [1] api      │ │* d4e5f6g fix: leak       alice  1d          │
│   [2] web      │ │ * 7h8i9j refactor api    bob    3d          │
│   [3] tooling  │ │/                                            │
│                │ * k0l1m2n initial          johno  2w          │
└────────────────┴───────────────────────────────────────────────┘
```

## How it works

`gitgraph.nvim` is single-repo by design: one global `git_cmd`, one
singleton buffer. `gitsgraph.nvim` re-`setup()`s it before each draw,
swapping in `git_cmd = "git -C <repo>"` and per-repo hooks. Switching
repos is therefore just a config swap + redraw — no shelling out, no
buffer juggling.

Repo discovery is a depth-limited filesystem walk from `cwd` that stops
at any directory containing a `.git` (file or dir) and skips the usual
build-output suspects (`node_modules`, `target`, `dist`, …). The walker
treats each `.git` as a working-tree boundary, so submodules don't
double-list under their parent.

Pressing `<CR>` on a commit calls a hook with the commit object and the
repo path. The default hook opens
[`diffview.nvim`](https://github.com/sindrets/diffview.nvim) in a fresh
tab with `tcd` set to the right repo, so the diff is scoped correctly
even when your nvim `cwd` is the multi-repo root. If `diffview.nvim`
isn't installed, the hook just notifies the hash.

## Requirements

- Neovim 0.10+
- [`isakbm/gitgraph.nvim`](https://github.com/isakbm/gitgraph.nvim) — required
- [`sindrets/diffview.nvim`](https://github.com/sindrets/diffview.nvim) — optional (default Enter handler)

## Install (lazy.nvim)

```lua
{
  "yongjohnlee80/gitsgraph.nvim",
  version = "^0.1.0",
  dependencies = { "isakbm/gitgraph.nvim" },
  cmd = { "GitsGraph", "GitsGraphToggle", "GitsGraphClose", "GitsGraphRefresh" },
  keys = {
    { "<leader>gt", function() require("gitsgraph").toggle() end, desc = "gitsgraph: toggle" },
  },
  opts = {},
}
```

> **Note:** don't call `gitgraph.setup()` yourself in your config —
> `gitsgraph.nvim` owns the gitgraph config and overwrites it on every
> repo switch. If you want to customize gitgraph (symbols, fields,
> date format), pass those through `gitsgraph`'s own opts.

## Commands

| Command            | Action                                  |
| ------------------ | --------------------------------------- |
| `:GitsGraph`       | Open the dashboard                      |
| `:GitsGraphToggle` | Toggle open/closed                      |
| `:GitsGraphClose`  | Close the dashboard                     |
| `:GitsGraphRefresh`| Rescan repos and reopen                 |

## Keymaps (left pane)

| Key      | Action                          |
| -------- | ------------------------------- |
| `1`–`9`  | Select repo *N*                 |
| `<CR>`   | Select repo at cursor           |
| `r`      | Rescan from current `cwd`       |
| `q`/`Esc`| Close                           |

`1`–`9` only fires while the left pane is focused. From the graph
pane, `<C-w>h` to focus left, then number-key.

In the graph pane, all of `gitgraph.nvim`'s own bindings apply. `<CR>`
on a commit triggers the per-repo hook (default: open Diffview).

## Configuration

```lua
require("gitsgraph").setup({
  -- Discovery root. nil = use cwd at :GitsGraph time.
  root = nil,
  max_depth = 4,
  left_width = 30,

  -- Directory names skipped during discovery.
  skip_dirs = {
    ['node_modules'] = true,
    ['target']       = true,
    ['build']        = true,
    ['dist']         = true,
    ['.cache']       = true,
    ['.direnv']      = true,
    ['.next']        = true,
    ['vendor']       = true,
    ['__pycache__']  = true,
  },

  -- Forwarded to gitgraph's `format`.
  format_fields = { 'hash', 'author', 'timestamp', 'branch_name', 'tag' },
  date_format   = '%Y-%m-%d %H:%M',

  -- Forwarded to gitgraph.draw()'s args.
  max_count = 5000,
  all       = true,

  -- Override the Enter hook. Receives the gitgraph commit + the repo path.
  on_select_commit = function(commit, repo_path)
    -- e.g. open lazygit on that hash, copy to clipboard, fugitive show, ...
  end,
  on_select_range_commit = function(from, to, repo_path)
    -- ...
  end,
})
```

## Roadmap

- v0.2 — branches/tags listed inside the selected repo's left section,
  with `<CR>` scrolling the graph to that ref.
- v0.2 — bare-repo + worktree grouping (one bare-parent header with
  worktrees nested under it instead of N flat entries).
- v0.3 — filters: by branch, by author, by message text. Mirroring the
  IntelliJ git log filter row.
