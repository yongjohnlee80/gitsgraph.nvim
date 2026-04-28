local M = {}

---@param root string  absolute path
---@param max_depth integer
---@param skip_dirs table<string, boolean>
---@return string[]    absolute working-tree paths
function M.discover(root, max_depth, skip_dirs)
  local results = {}
  local seen    = {}

  local function walk(dir, depth)
    if depth > max_depth then return end
    local fd = vim.uv.fs_scandir(dir)
    if not fd then return end

    local subdirs  = {}
    local has_git  = false

    while true do
      local name, t = vim.uv.fs_scandir_next(fd)
      if not name then break end
      if name == '.git' then
        has_git = true
      elseif t == 'directory'
        and not skip_dirs[name]
        and not name:match('^%.')
      then
        subdirs[#subdirs + 1] = name
      end
    end

    if has_git then
      if not seen[dir] then
        seen[dir] = true
        results[#results + 1] = dir
      end
      -- Don't descend into a working tree; submodules etc. would surface
      -- their own log under the parent and double-up the list.
      return
    end

    for _, name in ipairs(subdirs) do
      walk(dir .. '/' .. name, depth + 1)
    end
  end

  walk(root, 0)
  table.sort(results)
  return results
end

---@param path string
---@param root string
---@return string label
function M.label(path, root)
  if path == root then
    return vim.fn.fnamemodify(path, ':t')
  end
  if vim.startswith(path, root .. '/') then
    return path:sub(#root + 2)
  end
  return vim.fn.fnamemodify(path, ':~')
end

return M
