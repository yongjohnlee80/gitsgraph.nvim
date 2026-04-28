-- gitsgraph.nvim — multi-repo git-graph dashboard wrapping isakbm/gitgraph.nvim.
--
-- Renders inside a single floating panel with two inner panes: a numbered
-- repo picker on the left and the gitgraph buffer on the right. Discovery
-- is bare-aware — for projects using a bare repo + linked worktrees the
-- whole project collapses to a single entry and queries hit the bare via
-- `--git-dir=<common>` for unified history.
--
-- Root capture matches remote-sync.nvim: cwd at first :GitsGraph call is
-- saved and reused for the rest of the session. :GitsGraphSetRoot or
-- require('gitsgraph').set_root(path) relocates explicitly.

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

function M.close()             ui.close()        end
function M.toggle()            ui.toggle()       end
function M.refresh()           ui.refresh()      end
function M.set_root(path)      ui.set_root(path) end

return M
