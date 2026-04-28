-- gitsgraph.nvim — right-pane diff preview.
--
-- Updates as the cursor moves over commits in the graph buffer. Shows
-- `git show --stat <hash>` (commit metadata + per-file change summary),
-- which is compact enough to live alongside the graph without horizontal
-- pressure. <CR> on a commit still opens the full unified diff via the
-- modal float in diff.lua.
--
-- Per-(repo, hash) memoization. CursorMoved is debounced so fast scroll
-- doesn't fire one git invocation per row.

local M = {}

local cache = {}  ---@type table<string, string[]>  key = common_dir..':'..hash

local function key(repo, hash)
  return repo.common_dir .. ':' .. hash
end

---@param buf integer
---@param repo {common_dir: string}
---@param hash string?
function M.update(buf, repo, hash)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then return end
  if not hash or hash == '' then
    M.clear_buffer(buf)
    return
  end

  local k = key(repo, hash)
  local lines = cache[k]
  if not lines then
    local cmd = {
      'git', '--git-dir=' .. repo.common_dir,
      'show', '--stat', '--no-color', '--format=fuller', hash,
    }
    local out = vim.fn.systemlist(cmd)
    if vim.v.shell_error ~= 0 then
      lines = { '(gitsgraph: git show failed)', '' }
      vim.list_extend(lines, out)
    else
      lines = out
    end
    cache[k] = lines
  end

  vim.api.nvim_set_option_value('modifiable', true,  { buf = buf })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_set_option_value('modifiable', false, { buf = buf })
end

---@param buf integer
function M.clear_buffer(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then return end
  vim.api.nvim_set_option_value('modifiable', true,  { buf = buf })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, {})
  vim.api.nvim_set_option_value('modifiable', false, { buf = buf })
end

function M.clear_cache()
  cache = {}
end

return M
