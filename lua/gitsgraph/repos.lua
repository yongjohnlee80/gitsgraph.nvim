local M = {}

-- Probe a directory for git metadata. Single `git rev-parse` invocation
-- returns the canonical git-common-dir (the bare repo path for worktree
-- layouts), whether the repo is bare, and whether the probe location is
-- itself a working tree. Returns nil if `dir` isn't inside a git repo
-- or if git isn't on PATH.
---@param dir string  absolute path
---@return {common_dir: string, is_bare: boolean, is_working_tree: boolean}?
local function probe(dir)
  local out = vim.fn.systemlist({
    'git', '-C', dir, 'rev-parse',
    '--path-format=absolute',
    '--git-common-dir',
    '--is-bare-repository',
    '--is-inside-work-tree',
  })
  if vim.v.shell_error ~= 0 or #out < 3 then return nil end
  -- Trim possible trailing slash for stable dedupe keys.
  local common = (out[1] or ''):gsub('/+$', '')
  return {
    common_dir       = common,
    is_bare          = out[2] == 'true',
    is_working_tree  = out[3] == 'true',
  }
end

---@param common_dir string
---@param root string
---@return string label
local function derive_label(common_dir, root)
  -- common_dir is usually <project>/.git or <project>/.bare. The "project"
  -- is the dir above. For a regular non-worktree repo, common_dir's parent
  -- is the working tree.
  local project = vim.fn.fnamemodify(common_dir, ':h')
  if project == root then
    return vim.fn.fnamemodify(project, ':t')
  end
  if vim.startswith(project, root .. '/') then
    return project:sub(#root + 2)
  end
  return vim.fn.fnamemodify(project, ':~')
end

-- Walk `root` looking for `.git` markers. Each marker is probed; results
-- are deduped by canonical common-dir so a bare + N linked worktrees
-- collapse to a single entry. The first working tree we find for a given
-- common-dir is recorded as `sample_worktree` (used as the cwd target
-- for diffview and the gitgraph pre-check).
---@param root string  absolute path
---@param max_depth integer
---@param skip_dirs table<string, boolean>
---@return {common_dir: string, label: string, sample_worktree: string?, is_bare: boolean}[]
function M.discover(root, max_depth, skip_dirs)
  local results = {}
  local seen    = {} ---@type table<string, integer>  common_dir -> index in results

  local function record(parent_dir, info)
    local idx = seen[info.common_dir]
    if idx then
      -- Already have this repo; upgrade sample_worktree if we found one.
      if info.is_working_tree and not results[idx].sample_worktree then
        results[idx].sample_worktree = parent_dir
      end
      return
    end
    results[#results + 1] = {
      common_dir      = info.common_dir,
      label           = derive_label(info.common_dir, root),
      sample_worktree = info.is_working_tree and parent_dir or nil,
      is_bare         = info.is_bare,
    }
    seen[info.common_dir] = #results
  end

  local function walk(dir, depth)
    if depth > max_depth then return end
    local fd = vim.uv.fs_scandir(dir)
    if not fd then return end

    local subdirs = {}
    local has_git = false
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
      local info = probe(dir)
      if info then
        record(dir, info)
        if not info.is_bare then
          -- Regular working tree — don't descend (submodules etc shouldn't
          -- surface as separate top-level entries).
          return
        end
        -- Bare-repo parent: keep recursing into siblings, the linked
        -- worktrees are likely there.
      end
    end

    for _, name in ipairs(subdirs) do
      walk(dir .. '/' .. name, depth + 1)
    end
  end

  walk(root, 0)
  table.sort(results, function(a, b) return a.label < b.label end)
  return results
end

return M
