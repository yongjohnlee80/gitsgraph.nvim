-- gitsgraph.nvim — multi-repo git-graph dashboard wrapping isakbm/gitgraph.nvim.
--
-- Layout:
--   ┌────────────────┬──────────────────────────────────────────────┐
--   │ Repos (1–9)    │ gitgraph.nvim buffer                         │
--   │ ▶ [1] foo      │   *  hash  subject       author    date      │
--   │   [2] bar      │   │* ...                                     │
--   │   [3] baz      │                                              │
--   └────────────────┴──────────────────────────────────────────────┘
--
-- Per-repo isolation: before each draw we re-call gitgraph.setup() with
-- `git_cmd = "git -C <repo>"` and hooks that close over the repo path.
-- gitgraph.nvim keeps a singleton config + buffer, so this swaps the
-- whole render context cleanly without leaking state across repos.

local M = {}

local config = require('gitsgraph.config')
local ui     = require('gitsgraph.ui')

---@param opts table?
function M.setup(opts)
  config.merge(opts)
end

function M.open()
  if not pcall(require, 'gitgraph') then
    vim.notify('[gitsgraph] gitgraph.nvim is required', vim.log.levels.ERROR)
    return
  end
  ui.open()
end

function M.close()   ui.close()   end
function M.toggle()  ui.toggle()  end
function M.refresh() ui.refresh() end

return M
