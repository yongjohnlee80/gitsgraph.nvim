local M = {}

M.defaults = {
  -- Discovery root override. nil = capture cwd on first :GitsGraph call
  -- and reuse it for the rest of the session (matches remote-sync.nvim's
  -- "snap to first invocation" behavior). Use :GitsGraphSetRoot or
  -- require('gitsgraph').set_root(path) to relocate explicitly.
  root = nil,

  -- How many directory levels deep to scan for .git markers.
  max_depth = 4,

  -- Float layout (editor-relative percentages of the available area).
  width_pct  = 0.9,
  height_pct = 0.85,

  -- Hard cap on the outer panel width. math.huge = no cap (default,
  -- panel uses the full `width_pct` of the editor). Set to e.g. 200 if
  -- you want to prevent the panel from sprawling across an ultrawide
  -- and stranding the preview at the screen edge.
  panel_max_width = math.huge,

  -- Diff float layout (used by default <CR>-on-commit handler).
  diff_width_pct  = 0.85,
  diff_height_pct = 0.85,

  -- Width of the left repo pane *inside* the panel.
  left_width = 30,

  -- Right preview pane (diff summary for the commit under cursor).
  --
  -- preview_width: hard cap. The pane shrinks below this on smaller
  --   terminals so the middle (graph) pane keeps at least
  --   `preview_min_middle` cols of breathing room. Set to 0 to disable.
  -- preview_min_width: floor. If scaling would push the preview below
  --   this, the preview pane is dropped entirely (2-pane fallback)
  --   rather than rendering an unreadably narrow stat column.
  -- preview_min_middle: minimum graph width to preserve before the
  --   preview gets shrunk further.
  preview_width      = 110,
  preview_min_width  = 30,
  preview_min_middle = 80,

  -- Debounce window for preview refresh on CursorMoved.
  preview_debounce_ms = 80,

  border = 'rounded',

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

  -- Per-commit hooks. Each receives (commit, repo) where `repo` is the
  -- discovery entry: { common_dir, label, sample_worktree, is_bare }.
  -- nil = use built-in handler (Diffview if available, else notify).
  on_select_commit       = nil,
  on_select_range_commit = nil,
}

M.values = vim.deepcopy(M.defaults)

function M.merge(opts)
  M.values = vim.tbl_deep_extend('force', M.values, opts or {})
end

return M
