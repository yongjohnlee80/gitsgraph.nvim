-- gitsgraph.nvim — async git operations.
--
-- Currently just fetch / fetch-all. Uses vim.system (nvim 0.10+),
-- bound by a per-invocation timeout so a hanging remote can't lock
-- the panel. Notifications are scheduled onto the main loop so they
-- don't fire from inside libuv callbacks.

local M = {}

local FETCH_TIMEOUT_MS = 30 * 1000

-- Bare repos created with `git clone --bare <url>` ship with a mirror
-- refspec (`+refs/heads/*:refs/heads/*`); when that gets unset to break
-- the mirror behavior without being replaced, the remote stays silently
-- fetch-deaf — `git fetch --all` reports success but writes no
-- `refs/remotes/<name>/*`. We back-fill the conventional refspec for
-- any remote missing one. Never overwrites an existing refspec, so
-- partial-mirror or custom layouts are left alone.
---@param git_dir string
local function ensure_refspecs(git_dir)
  local remotes = vim.system(
    { 'git', '--git-dir=' .. git_dir, 'remote' },
    { text = true }
  ):wait()
  if remotes.code ~= 0 then return end
  for name in (remotes.stdout or ''):gmatch('[^\r\n]+') do
    local existing = vim.system(
      { 'git', '--git-dir=' .. git_dir, 'config', '--get',
        'remote.' .. name .. '.fetch' },
      { text = true }
    ):wait()
    if existing.code ~= 0 or vim.trim(existing.stdout or '') == '' then
      vim.system(
        { 'git', '--git-dir=' .. git_dir, 'config',
          'remote.' .. name .. '.fetch',
          '+refs/heads/*:refs/remotes/' .. name .. '/*' },
        { text = true }
      ):wait()
      vim.notify(
        string.format('[gitsgraph] set missing fetch refspec for %s', name),
        vim.log.levels.INFO
      )
    end
  end
end

---@param repo {common_dir: string, label: string}
---@param on_done fun(ok: boolean, stderr: string?)?
function M.fetch(repo, on_done)
  ensure_refspecs(repo.common_dir)
  vim.notify('[gitsgraph] fetching ' .. repo.label .. '…', vim.log.levels.INFO)
  vim.system(
    { 'git', '--git-dir=' .. repo.common_dir, 'fetch', '--all', '--prune' },
    { text = true, timeout = FETCH_TIMEOUT_MS },
    vim.schedule_wrap(function(result)
      local ok = result.code == 0
      if ok then
        vim.notify('[gitsgraph] fetched ' .. repo.label, vim.log.levels.INFO)
      else
        vim.notify(string.format('[gitsgraph] fetch failed (%s): %s',
                   repo.label, (result.stderr or ''):gsub('\n+$', '')),
                   vim.log.levels.ERROR)
      end
      if on_done then on_done(ok, result.stderr) end
    end)
  )
end

-- List worktrees attached to a bare repo by parsing `git worktree list
-- --porcelain`. The bare repo itself is filtered out (it shows up as
-- an entry with a `bare` line and no HEAD/branch). Sync — porcelain
-- parsing is fast enough to run on the UI thread for a panel render.
---@param git_dir string
---@return { path: string, branch: string?, sha: string?, detached: boolean? }[]
function M.list_worktrees(git_dir)
  local result = vim.system(
    { 'git', '--git-dir=' .. git_dir, 'worktree', 'list', '--porcelain' },
    { text = true }
  ):wait()
  if result.code ~= 0 then return {} end
  local out = {}
  local cur
  local function flush()
    if cur and not cur.bare then out[#out + 1] = cur end
    cur = nil
  end
  for line in (result.stdout or ''):gmatch('[^\r\n]+') do
    local key, val = line:match('^(%S+)%s*(.*)$')
    if key == 'worktree' then
      flush()
      cur = { path = val }
    elseif cur then
      if key == 'HEAD' then
        cur.sha = val
      elseif key == 'branch' then
        cur.branch = val:gsub('^refs/heads/', '')
      elseif line == 'detached' then
        cur.detached = true
      elseif line == 'bare' then
        cur.bare = true
      end
    end
  end
  flush()
  return out
end

-- Inspect a worktree's pull state relative to origin/<branch>. Sync —
-- all calls are local rev-parse / merge-base / status reads.
---@param wt { path: string, branch: string?, sha: string? }
---@return { state: string, branch: string?, remote_ref: string?, dirty: boolean?, ahead_count: integer?, dirty_count: integer?, local_sha: string?, remote_sha: string? }
--   state ∈ "detached" | "no_remote" | "uptodate" | "ff" | "ahead" | "diverged"
function M.pull_status(wt)
  if not wt.branch then return { state = 'detached' } end
  local remote_ref = 'origin/' .. wt.branch
  local function git_at(args)
    local cmd = { 'git', '-C', wt.path }
    for _, a in ipairs(args) do cmd[#cmd + 1] = a end
    return vim.system(cmd, { text = true }):wait()
  end

  local rcheck = git_at({ 'rev-parse', '--verify', '--quiet', remote_ref })
  if rcheck.code ~= 0 then
    return { state = 'no_remote', branch = wt.branch, remote_ref = remote_ref }
  end
  local remote_sha = vim.trim(rcheck.stdout or '')
  local local_sha = vim.trim(git_at({ 'rev-parse', 'HEAD' }).stdout or '')

  -- `--untracked-files=no` so the wt-link `.claude` symlink (and other
  -- untracked content) doesn't trip the prompt. `git reset --hard` only
  -- rewrites tracked files; untracked content survives. Use the same
  -- semantic for the ff path — `git merge --ff-only` also doesn't touch
  -- untracked files.
  local porcelain = vim.trim(
    git_at({ 'status', '--porcelain', '--untracked-files=no' }).stdout or ''
  )
  local dirty_count = 0
  if porcelain ~= '' then
    for _ in porcelain:gmatch('[^\r\n]+') do dirty_count = dirty_count + 1 end
  end
  local dirty = dirty_count > 0

  local state, ahead_count
  if local_sha == remote_sha then
    state = 'uptodate'
  else
    local local_anc  = git_at({ 'merge-base', '--is-ancestor', 'HEAD', remote_ref })
    local remote_anc = git_at({ 'merge-base', '--is-ancestor', remote_ref, 'HEAD' })
    if local_anc.code == 0 then
      state = 'ff'
    elseif remote_anc.code == 0 then
      state = 'ahead'
    else
      state = 'diverged'
      -- Count commits that would be discarded by `reset --hard <remote_ref>`:
      -- commits reachable from HEAD but not from the remote.
      local rev = git_at({ 'rev-list', '--count', remote_ref .. '..HEAD' })
      ahead_count = tonumber(vim.trim(rev.stdout or '')) or 0
    end
  end

  return {
    state        = state,
    branch       = wt.branch,
    remote_ref   = remote_ref,
    dirty        = dirty,
    dirty_count  = dirty_count,
    ahead_count  = ahead_count,
    local_sha    = local_sha,
    remote_sha   = remote_sha,
  }
end

-- Apply a pull to one worktree. Async (calls on_done with ok+stderr).
---@param wt { path: string, branch: string }
---@param mode string  -- "ff" | "reset"
---@param on_done fun(ok: boolean, err: string?)
function M.pull_apply(wt, mode, on_done)
  local remote_ref = 'origin/' .. wt.branch
  local cmd
  if mode == 'ff' then
    cmd = { 'git', '-C', wt.path, 'merge', '--ff-only', remote_ref }
  elseif mode == 'reset' then
    cmd = { 'git', '-C', wt.path, 'reset', '--hard', remote_ref }
  else
    on_done(false, 'unknown mode: ' .. mode)
    return
  end
  vim.system(cmd, { text = true }, vim.schedule_wrap(function(result)
    local ok = result.code == 0
    on_done(ok, ok and nil or vim.trim(result.stderr or ''))
  end))
end

---@param repos {common_dir: string, label: string}[]
---@param on_progress fun(idx: integer, ok: boolean)?
---@param on_done fun()?
function M.fetch_all(repos, on_progress, on_done)
  if #repos == 0 then if on_done then on_done() end return end
  local i = 0
  local function next_one()
    i = i + 1
    if i > #repos then
      vim.notify('[gitsgraph] fetch all done (' .. #repos .. ' repos)',
                 vim.log.levels.INFO)
      if on_done then on_done() end
      return
    end
    M.fetch(repos[i], function(ok)
      if on_progress then on_progress(i, ok) end
      next_one()
    end)
  end
  next_one()
end

return M
