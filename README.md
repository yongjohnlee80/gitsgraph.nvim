# gitsgraph.nvim

> ## ⚠ Archived — moved into [worktree.nvim](https://github.com/yongjohnlee80/worktree.nvim)
>
> **This repository is no longer maintained.** Every feature from
> `gitsgraph.nvim` has been folded into [`worktree.nvim`](https://github.com/yongjohnlee80/worktree.nvim)'s
> upcoming `v0.2.0` release as the `worktree.graph` view. The two
> plugins always solved overlapping problems on the same data shape
> (multi-repo + worktree-aware); consolidating under `worktree.nvim`
> removes duplicate `git worktree list` parsing, duplicate workspace-
> root state, and duplicate UI shell code.
>
> ### Migration
>
> 1. Install [`worktree.nvim`](https://github.com/yongjohnlee80/worktree.nvim)
>    (and its foundation [`auto-core.nvim`](https://github.com/yongjohnlee80/auto-core.nvim)).
> 2. Remove your `gitsgraph.nvim` plugin spec.
> 3. Use `:WorktreeGraph` (or the `<leader>gt` keybinding, preserved
>    from gitsgraph for muscle-memory carry-over) to open the new view.
>
> ### Feature parity (`worktree.graph`)
>
> - Multi-repo discovery + numbered repo picker (1-9 keymaps preserved)
> - `isakbm/gitgraph.nvim`-rendered commit graph in the middle pane
> - `git show --stat` preview in the right pane (cursor-driven, debounced)
> - `<CR>` opens the full unified diff in a top-zindex float
> - `f` / `F` fetch one repo / fetch all (sequential)
> - `p` pull (context-aware: cursor on repo row → pull all worktrees;
>   cursor on worktree row → pull that worktree). Verbatim
>   `vim.ui.select` prompt UX from gitsgraph for diverged / dirty
>   cases ("Force pull" / "Cancel")
> - `D` destroy worktree + local branch with the same prompt UX as
>   gitsgraph ("Force destroy" / "Destroy" / "Cancel" depending on
>   dirty state)
> - `r` rescan, `q` close, `<Tab>` / `<S-Tab>` pane cycle
>
> The architectural lift sent the foundational queries (`fan_out`,
> `show_stat`, `show_diff`) to `auto-core.git.graph` and the mutating
> ops (`fetch`, `pull`, `worktree.destroy`) to `auto-core.git.{fetch,
> pull,worktree}`, so any future consumer can reuse the same surface
> without re-implementing them. See ADR 0007
> (`worktree-absorbs-gitsgraph-via-auto-core`) for the full rationale.
>
> ---
>
> *Original README below for historical reference.*

> One floating panel. Every repo under your root. Three panes: pick,
> graph, preview. `<CR>` for the full diff. `q` to close. No tabs were
> harmed in the making of this plugin.

`gitgraph.nvim` is great. But it shows you *one* repo at a time, and
once you live in a multi-project root or a bare-repo + worktree setup,
"one repo at a time" stops being a feature and starts being a chore.
`gitsgraph.nvim` is the chore-killer: a single floating dashboard with
a numbered repo picker on the left, an IntelliJ-style git graph in the
middle, and a live `git show --stat` preview on the right. Press `1`.
Press `2`. Press `3`. Watch the preview update as you scroll. Hit
`<CR>` for the full diff. Done.

```
┌─ gitsgraph ───────────────────────────────────────────────────────────────┐
│ Repos (4) — ~/Src      │ Graph: api          │ Preview                    │
│                        │                     │                            │
│ ▶ [1] api              │ * a1b2c3 feat:oauth │ commit a1b2c3def...        │
│   [2] cli              │ │* d4e5f6 fix:leak  │ Author: johno              │
│   [3] web              │ │ * 7h8i9j refactor │ Date:   Mon Apr 28 ...     │
│   [4] tooling (bare)   │ │/                  │                            │
│                        │ * k0l1m2 initial    │     feat: add oauth        │
│  1-9 / <CR> select     │                     │                            │
│  <Tab> cycle  q close  │                     │  src/auth.go | 12 ++++--   │
└───────────────────────────────────────────────────────────────────────────┘
```

## Why this exists

Three real itches:

1. **Multi-repo monorepo-of-repos.** You have a directory full of related
   projects (microservices, SDKs across languages, plugins) and want the
   IntelliJ "switch-to-repo dropdown + log" experience without firing up
   IntelliJ.
2. **Bare-repo + worktrees layouts.** If you use the `<project>/.git/`
   bare + sibling worktree pattern, you don't want N rows for N
   worktrees of the same project. You want **one row** showing the
   unified history. `gitsgraph` dedupes by `git rev-parse --git-common-dir`,
   so a bare with five linked worktrees collapses to a single entry.
3. **`lazygit` is amazing for *acting*, less amazing for *seeing across
   repos*.** This plugin doesn't compete with lazygit — it complements
   it. Browse the graph here, jump to lazygit for the actual surgery.

## Architecture (the boring honest part)

`gitsgraph` is a thin orchestrator over
[`isakbm/gitgraph.nvim`](https://github.com/isakbm/gitgraph.nvim) — it
does **not** reimplement the graph renderer. What it adds:

- **Discovery:** depth-limited walk of your root for `.git` markers,
  with a single `git rev-parse` probe per hit to figure out:
  is this bare? is it a working tree? what's the canonical common-dir?
  Results are deduped by common-dir.
- **Per-repo isolation:** before each draw we `vim.fn.chdir()` to the
  active repo's worktree and restore after. (gitgraph has a
  module-load-time captured-config bug that swallows `git_cmd`
  overrides — cwd is the only reliable lever. There's a long comment
  in `ui.lua` explaining this so you don't trip on it again later.)
- **Float layout:** outer rounded-border panel framing three inner
  panes (left repo picker / middle graph / right preview). The
  preview pane auto-disables if the terminal is too narrow.
- **Live preview:** CursorMoved on the graph buffer fires a debounced
  `git show --stat <hash>` and pipes it into the right pane. Per-repo
  cache so repeat visits are instant.
- **Float diff on `<CR>`:** instead of taking over a tab with
  diffview, `git show <hash>` lands in a centered float with
  `filetype=git` for syntax highlighting. `q` dismisses, panel is
  preserved underneath.
- **Root snap:** cwd at first invocation is captured and reused for the
  rest of the session (mirrors `remote-sync.nvim`). cd around all you
  want; the dashboard remembers where you started.

## Requirements

- Neovim 0.10+ (uses `vim.uv`, modern `nvim_open_win` API)
- [`isakbm/gitgraph.nvim`](https://github.com/isakbm/gitgraph.nvim) — required
- That's it. The diff and preview pipelines run plain `git` —
  no `diffview.nvim`, no `fugitive`, no `gitsigns`.

## Install (lazy.nvim)

```lua
{
  "yongjohnlee80/gitsgraph.nvim",
  version = "^0.1.0",
  dependencies = { "isakbm/gitgraph.nvim" },
  cmd  = { "GitsGraph", "GitsGraphToggle", "GitsGraphClose",
           "GitsGraphRefresh", "GitsGraphSetRoot" },
  keys = {
    { "<leader>gt", function() require("gitsgraph").toggle() end,
      desc = "gitsgraph: toggle multi-repo graph" },
  },
  opts = {},
}
```

> **Heads-up.** Don't call `require('gitgraph').setup()` yourself.
> `gitsgraph` owns the gitgraph config and overwrites `format` + `hooks`
> on every repo switch. (`git_cmd` it leaves alone — see the captured-
> config note in the architecture section.)

## Commands

| Command                   | What it does                                |
| ------------------------- | ------------------------------------------- |
| `:GitsGraph`              | Open the dashboard                          |
| `:GitsGraphToggle`        | Toggle open/closed                          |
| `:GitsGraphClose`         | Close                                       |
| `:GitsGraphRefresh`       | Rescan repos under the saved root           |
| `:GitsGraphSetRoot [dir]` | Relocate the saved root (default: cwd)      |

## Keymaps

### Anywhere in the panel

| Key         | Action                              |
| ----------- | ----------------------------------- |
| `<Tab>`     | Cycle panes forward                 |
| `<S-Tab>`   | Cycle panes backward                |
| `q`         | Close the panel                     |

### Left pane (repo picker)

| Key         | Action                              |
| ----------- | ----------------------------------- |
| `1`–`9`     | Select repo *N*                     |
| `<CR>`      | Select repo at cursor               |
| `f`         | Fetch the selected repo + redraw    |
| `F`         | Fetch all repos (sequential) + redraw |
| `p`         | Pull worktree(s) — repo row pulls all, worktree row pulls one |
| `D`         | Destroy worktree + local branch (worktree row only) |
| `r`         | Rescan within the saved root        |
| `<Esc>`     | Close                               |

While a fetch is in flight the repo line shows a `⟳` marker. If you
hit `f`/`F` from the graph or preview pane it acts on the currently
selected repo — same as if you'd pressed it from the picker.

`D` is local-only: it runs `git worktree remove` and `git branch -D` on
the worktree under the cursor. The remote branch is left untouched —
delete it from the GitHub UI (or `git push origin --delete <branch>`)
if you want it gone there too. If the worktree has uncommitted changes
you get a confirmation prompt before `--force` is applied.

### Middle pane (graph)

All of `gitgraph.nvim`'s own bindings apply. `<CR>` on a commit opens
the **full diff** in a centered float (`git show <hash>`, with
`filetype=git` for highlighting). Visual-select a range and `<CR>`
opens the diff between endpoints. `q` / `<Esc>` dismisses the diff
float; the panel underneath is preserved.

### Right pane (preview)

Cursor-tracked: as you move on the graph, this pane shows
`git show --stat --format=fuller <hash>` for the commit under cursor,
debounced 80 ms. Per-(repo, hash) cache so revisits are instant. You
can focus this pane (`<Tab>`-cycle to it) to scroll a large stat list.

## Configuration

Defaults live in [`lua/gitsgraph/config.lua`](lua/gitsgraph/config.lua):

```lua
require("gitsgraph").setup({
  -- Discovery root override. nil = capture cwd at first :GitsGraph.
  root = nil,
  max_depth = 4,

  -- Outer panel.
  width_pct       = 0.9,
  height_pct      = 0.85,
  panel_max_width = 200,   -- caps the panel on ultrawide displays so the
                           -- preview doesn't get stranded at the screen edge
  border          = "rounded",

  -- Inner panes.
  left_width          = 30,
  preview_width       = 80,   -- max preview width; scales DOWN on smaller
                              -- terminals so the graph keeps preview_min_middle
  preview_min_width   = 30,   -- below this, the preview pane is dropped entirely
  preview_min_middle  = 40,   -- minimum graph width to preserve while scaling
  preview_debounce_ms = 80,

  -- Modal full-diff float (opened on <CR>).
  diff_width_pct  = 0.85,
  diff_height_pct = 0.85,

  -- Forwarded to gitgraph.
  format_fields = { 'hash', 'author', 'timestamp', 'branch_name', 'tag' },
  date_format   = '%Y-%m-%d %H:%M',
  max_count     = 5000,
  all           = true,

  -- Override the Enter hooks. Each receives (commit, repo) where `repo`
  -- has { common_dir, label, sample_worktree, is_bare }. Default opens
  -- the float-based diff viewer (lua/gitsgraph/diff.lua).
  on_select_commit = function(commit, repo)
    -- Opt back into diffview.nvim if you prefer:
    -- vim.cmd('tabnew')
    -- vim.cmd('tcd ' .. vim.fn.fnameescape(repo.sample_worktree))
    -- vim.cmd('DiffviewOpen ' .. commit.hash .. '^!')
  end,
  on_select_range_commit = function(from, to, repo) end,
})
```

### Disabling the preview pane

Set `preview_width = 0`, or it'll auto-disable when the resulting graph
pane would be narrower than `preview_min_middle` (default 40).

### Excluding directories from discovery

Defaults skip `node_modules`, `target`, `build`, `dist`, `.cache`,
`.direnv`, `.next`, `vendor`, `__pycache__`, plus anything starting
with `.` (except `.git`). To extend:

```lua
require("gitsgraph").setup({
  skip_dirs = vim.tbl_extend("force",
    require("gitsgraph.config").defaults.skip_dirs,
    { ['my-huge-thing'] = true }),
})
```

## Worktree note

If you use the bare-repo + linked-worktrees pattern (`<project>/.git/`
bare with `<project>/main/`, `<project>/feature-x/` etc. as siblings),
`gitsgraph` shows **one** entry per project with `(bare)` next to it.
Internally it queries via `git --git-dir=<bare>` so the log unifies
all branches across all worktrees. The first working tree it discovers
is recorded as the "sample worktree" and used as the cwd target during
draw and as the working-tree base for the diff/preview commands.

## Roadmap

- **v0.2** — branches/tags listed inside the selected repo's left
  section, with `<CR>` scrolling the graph to that ref.
- **v0.2** — fuzzy-search the repo list when you have more than 9.
- **v0.3** — filter row (Branch / User / Date / Hash), mirroring the
  IntelliJ git log filter chips.
- **v0.3** — auto-refresh on `FocusGained` if the active repo's HEAD
  has moved.

## Acknowledgments

- [`isakbm/gitgraph.nvim`](https://github.com/isakbm/gitgraph.nvim) — does the actual graph rendering. Without it this plugin is just window-managing for sport.
- [`yongjohnlee80/remote-sync.nvim`](https://github.com/yongjohnlee80/remote-sync.nvim) — donor of the "snap to first cwd" pattern.

## License

MIT — see [LICENSE](LICENSE).
