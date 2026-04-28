local M = {}

M.defaults = {
  -- Discovery root. nil = use cwd at :GitsGraph time.
  root = nil,

  -- How many directory levels deep to scan for working trees.
  max_depth = 4,

  -- Width of the left repo pane.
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

  -- Forwarded into gitgraph.nvim's `format`.
  format_fields = { 'hash', 'author', 'timestamp', 'branch_name', 'tag' },
  date_format   = '%Y-%m-%d %H:%M',

  -- Forwarded into gitgraph.draw()'s args.
  max_count = 5000,
  all       = true,

  -- Per-commit hook. Receives the gitgraph commit and the repo path.
  -- nil = use the built-in handler (Diffview if available, else notify).
  on_select_commit       = nil,
  on_select_range_commit = nil,
}

M.values = vim.deepcopy(M.defaults)

function M.merge(opts)
  M.values = vim.tbl_deep_extend('force', M.values, opts or {})
end

return M
