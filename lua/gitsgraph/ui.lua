local M = {}

local config  = require('gitsgraph.config')
local repos   = require('gitsgraph.repos')
local diff    = require('gitsgraph.diff')
local preview = require('gitsgraph.preview')
local git     = require('gitsgraph.git')

---@class State
---@field root             string?
---@field bg_buf           integer?
---@field bg_win           integer?
---@field left_buf         integer?
---@field left_win         integer?
---@field right_win        integer?
---@field right_buf_seed   integer?
---@field preview_buf      integer?
---@field preview_win      integer?
---@field repos            table[]
---@field selected         integer?
---@field augroup          integer?
---@field preview_timer    any?
---@field fetching         table<integer, boolean>  idx -> in-flight fetch
---@field footer_buf       integer?
---@field footer_win       integer?
---@field line_map         table<integer, table>  row -> { kind, repo_idx, ... }
local state = {
  root = nil,
  bg_buf = nil, bg_win = nil,
  left_buf = nil, left_win = nil,
  right_win = nil, right_buf_seed = nil,
  preview_buf = nil, preview_win = nil,
  footer_buf = nil, footer_win = nil,
  repos = {}, selected = nil,
  augroup = nil, preview_timer = nil,
  fetching = {},
  line_map = {},
}

local HEADER_LINES = 2

-- ---------------------------------------------------------------------
-- default Enter hooks: route to the float-based diff viewer.
-- ---------------------------------------------------------------------

local function default_on_commit(commit, repo)
  diff.show_commit(repo, commit)
end

local function default_on_range(from, to, repo)
  diff.show_range(repo, from, to)
end

-- ---------------------------------------------------------------------
-- per-repo gitgraph configuration
--
-- IMPORTANT: gitgraph.nvim's git.lua does
--   `local config = require('gitgraph').config`
-- at MODULE LOAD time, capturing a reference to the initial defaults
-- table. Subsequent gitgraph.setup({git_cmd = ...}) reassigns M.config
-- to a NEW table, so git.lua's captured local still points at the
-- defaults — our git_cmd override is silently ignored.
--
-- Workaround: don't pass git_cmd here. In select_repo() we chdir() to
-- the active worktree before draw and restore after, so bare `git` runs
-- against the right repo.
-- ---------------------------------------------------------------------

local function configure_gitgraph_for(repo)
  local cfg = config.values
  local user_commit = cfg.on_select_commit
  local user_range  = cfg.on_select_range_commit

  require('gitgraph').setup({
    format = {
      timestamp = cfg.date_format,
      fields    = cfg.format_fields,
    },
    hooks = {
      on_select_commit = function(commit)
        if user_commit then user_commit(commit, repo)
        else default_on_commit(commit, repo) end
      end,
      on_select_range_commit = function(from, to)
        if user_range then user_range(from, to, repo)
        else default_on_range(from, to, repo) end
      end,
    },
  })
end

-- ---------------------------------------------------------------------
-- pane focus + cycling
-- ---------------------------------------------------------------------

local function pane_order()
  local order = {}
  if state.left_win    then order[#order + 1] = state.left_win end
  if state.right_win   then order[#order + 1] = state.right_win end
  if state.preview_win then order[#order + 1] = state.preview_win end
  return order
end

local function focus_left()
  if state.left_win and vim.api.nvim_win_is_valid(state.left_win) then
    vim.api.nvim_set_current_win(state.left_win)
  end
end

local function cycle(direction)
  local order = pane_order()
  if #order < 2 then return end
  local cur = vim.api.nvim_get_current_win()
  for i, w in ipairs(order) do
    if w == cur then
      local next_idx = (direction == 'forward')
        and ((i % #order) + 1)
        or  (((i - 2) % #order) + 1)
      local target = order[next_idx]
      if target and vim.api.nvim_win_is_valid(target) then
        vim.api.nvim_set_current_win(target)
      end
      return
    end
  end
  -- Fallback: focus left.
  focus_left()
end

-- ---------------------------------------------------------------------
-- left pane rendering
-- ---------------------------------------------------------------------

local function render_left()
  if not (state.left_buf and vim.api.nvim_buf_is_valid(state.left_buf)) then
    return
  end
  local lines = {
    string.format(' Repos (%d) — %s', #state.repos,
                  vim.fn.fnamemodify(state.root or '', ':~')),
    '',
  }
  -- line_map mirrors the rendered lines so <CR> / cursor logic can resolve
  -- a row back to its meaning without arithmetic. Header rows are unmapped
  -- (nil) so <CR> on them is a clean no-op.
  state.line_map = {}

  for i, entry in ipairs(state.repos) do
    local marker  = (state.selected == i) and '▶' or ' '
    local key     = (i <= 9) and tostring(i) or '·'
    local tag     = entry.is_bare and ' (bare)' or ''
    local fetchin = state.fetching[i] and ' ⟳' or ''
    lines[#lines + 1] = string.format('%s [%s] %s%s%s',
                                      marker, key, entry.label, tag, fetchin)
    state.line_map[#lines] = { kind = 'repo', repo_idx = i }

    -- Fan out worktrees of the selected repo only. Re-shelled every render
    -- (cheap; `git worktree list` is local-IO only) so freshly-added
    -- worktrees show up without an explicit rescan.
    if state.selected == i and entry.common_dir then
      local wts = git.list_worktrees(entry.common_dir)
      for j, wt in ipairs(wts) do
        local connector = (j == #wts) and '└─' or '├─'
        local label = wt.branch or (wt.detached and '(detached)' or '?')
        local sha7  = (wt.sha or ''):sub(1, 7)
        local suffix = (sha7 ~= '') and (' @' .. sha7) or ''
        lines[#lines + 1] = string.format('   %s %s%s', connector, label, suffix)
        state.line_map[#lines] = {
          kind = 'worktree', repo_idx = i, worktree = wt,
        }
      end
    end
  end
  -- Help text is rendered in the bottom footer strip, not here.

  vim.api.nvim_set_option_value('modifiable', true,  { buf = state.left_buf })
  vim.api.nvim_buf_set_lines(state.left_buf, 0, -1, false, lines)
  vim.api.nvim_set_option_value('modifiable', false, { buf = state.left_buf })
end

-- ---------------------------------------------------------------------
-- preview cursor-tracking (registered after each draw)
-- ---------------------------------------------------------------------

local function current_commit_hash()
  if not (state.right_win and vim.api.nvim_win_is_valid(state.right_win)) then
    return nil
  end
  local ok, draw_mod = pcall(require, 'gitgraph.draw')
  if not ok or not draw_mod.graph or #draw_mod.graph == 0 then return nil end
  local utils_ok, utils = pcall(require, 'gitgraph.utils')
  if not utils_ok then return nil end
  local row = vim.api.nvim_win_get_cursor(state.right_win)[1]
  local ok2, commit = pcall(utils.get_commit_from_row, draw_mod.graph, row)
  if not ok2 or not commit then return nil end
  return commit.hash
end

local function schedule_preview_update(repo)
  if not state.preview_buf then return end
  if state.preview_timer then
    pcall(function() state.preview_timer:stop(); state.preview_timer:close() end)
    state.preview_timer = nil
  end
  state.preview_timer = vim.defer_fn(function()
    state.preview_timer = nil
    preview.update(state.preview_buf, repo, current_commit_hash())
  end, config.values.preview_debounce_ms)
end

local function setup_preview_autocmd(repo)
  if not state.preview_buf or not state.augroup then return end
  -- Reset any previous CursorMoved binding so it points at the active repo.
  pcall(vim.api.nvim_clear_autocmds, {
    group = state.augroup, event = { 'CursorMoved' },
  })
  vim.api.nvim_create_autocmd('CursorMoved', {
    group = state.augroup,
    callback = function()
      if vim.api.nvim_get_current_win() == state.right_win then
        schedule_preview_update(repo)
      end
    end,
  })
end

-- ---------------------------------------------------------------------
-- fetch helpers (exposed via f / F keymaps)
-- ---------------------------------------------------------------------

-- Forward declaration so bind_*_keys / fetch_* can reference each other
-- without ordering churn.
local select_repo

local function fetch_one(idx)
  local entry = state.repos[idx]
  if not entry then return end
  if state.fetching[idx] then return end -- already in flight
  state.fetching[idx] = true
  render_left()
  git.fetch(entry, function(ok)
    state.fetching[idx] = nil
    render_left()
    if ok and state.selected == idx then
      -- Redraw the active repo so the new refs land in the graph.
      select_repo(idx)
    end
  end)
end

local function fetch_selected()
  if state.selected then fetch_one(state.selected) end
end

local function fetch_all()
  if #state.repos == 0 then return end
  -- Mark every repo as fetching so the ⟳ markers all light up.
  for i = 1, #state.repos do state.fetching[i] = true end
  render_left()
  git.fetch_all(state.repos,
    function(idx, _ok)
      state.fetching[idx] = nil
      render_left()
    end,
    function()
      for i = 1, #state.repos do state.fetching[i] = nil end
      render_left()
      if state.selected then select_repo(state.selected) end
    end)
end

-- ---------------------------------------------------------------------
-- pull helpers (exposed via p keymap)
-- ---------------------------------------------------------------------

-- Apply pull to one worktree, AFTER the parent repo has been fetched.
-- on_done is called when the pull finishes (or after the prompt is
-- declined / the worktree is skipped) so callers can serialize.
---@param wt { path: string, branch: string?, sha: string? }
---@param on_done fun()?
local function pull_one_post_fetch(wt, on_done)
  local function done() if on_done then on_done() end end
  if not wt.branch then
    vim.notify('[gitsgraph] ' .. wt.path .. ' is detached — skipping pull',
               vim.log.levels.WARN)
    return done()
  end
  local s = git.pull_status(wt)
  if s.state == 'no_remote' then
    vim.notify('[gitsgraph] no remote ref ' .. (s.remote_ref or '?') ..
               ' for ' .. wt.path, vim.log.levels.WARN)
    return done()
  end
  if s.state == 'uptodate' then
    vim.notify('[gitsgraph] ' .. s.branch .. ' already at ' .. s.remote_ref,
               vim.log.levels.INFO)
    return done()
  end
  if s.state == 'ahead' and not s.dirty then
    vim.notify('[gitsgraph] ' .. s.branch .. ' is ahead of ' .. s.remote_ref ..
               ' — nothing to pull', vim.log.levels.INFO)
    return done()
  end
  -- Clean fast-forward: silent.
  if s.state == 'ff' and not s.dirty then
    git.pull_apply(wt, 'ff', function(ok, err)
      if ok then
        vim.notify('[gitsgraph] fast-forwarded ' .. s.branch ..
                   ' → ' .. s.remote_ref, vim.log.levels.INFO)
        if state.selected then select_repo(state.selected) end
      else
        vim.notify('[gitsgraph] ff failed for ' .. s.branch .. ': ' ..
                   (err or ''), vim.log.levels.ERROR)
      end
      done()
    end)
    return
  end
  -- Anything destructive (dirty, diverged, ahead+dirty): prompt.
  local parts = {}
  if s.state == 'diverged' then
    parts[#parts + 1] = ('%d commit(s) will be discarded'):format(s.ahead_count or 0)
  end
  if s.dirty then
    parts[#parts + 1] = ('%d file(s) have uncommitted changes'):format(s.dirty_count or 0)
  end
  if s.state == 'ff' and s.dirty then
    parts[#parts + 1] = 'fast-forward possible but working tree dirty'
  end
  local prompt = string.format('%s vs %s — %s', s.branch, s.remote_ref,
                               table.concat(parts, '; '))
  vim.ui.select({ 'Force pull', 'Cancel' }, { prompt = prompt }, function(choice)
    if choice == 'Force pull' then
      git.pull_apply(wt, 'reset', function(ok, err)
        if ok then
          vim.notify('[gitsgraph] reset ' .. s.branch .. ' --hard ' ..
                     s.remote_ref, vim.log.levels.INFO)
          if state.selected then select_repo(state.selected) end
        else
          vim.notify('[gitsgraph] force pull failed for ' .. s.branch ..
                     ': ' .. (err or ''), vim.log.levels.ERROR)
        end
        done()
      end)
    else
      done()
    end
  end)
end

-- Fetch + pull a single worktree.
local function pull_one(repo, wt)
  git.fetch(repo, function(ok)
    if ok then pull_one_post_fetch(wt) end
  end)
end

-- Fetch + pull every worktree of a repo, sequentially so prompts don't
-- pile up on top of each other.
local function pull_repo_at(repo_idx)
  local repo = state.repos[repo_idx]
  if not repo then return end
  local wts = git.list_worktrees(repo.common_dir)
  if #wts == 0 then
    vim.notify('[gitsgraph] no worktrees to pull for ' .. repo.label,
               vim.log.levels.WARN)
    return
  end
  git.fetch(repo, function(fetched)
    if not fetched then return end
    local i = 0
    local function next_one()
      i = i + 1
      if i > #wts then return end
      pull_one_post_fetch(wts[i], next_one)
    end
    next_one()
  end)
end

-- ---------------------------------------------------------------------
-- destroy worktree (D) — local-only: removes the linked worktree and
-- deletes the local branch. Never touches the remote (user can do that
-- from the GitHub UI if they want). On uncommitted changes we prompt
-- before passing `--force`.
-- ---------------------------------------------------------------------

local function destroy_worktree_at(repo_idx, wt)
  local repo = state.repos[repo_idx]
  if not repo then return end
  local label = wt.branch or (wt.detached and '(detached)' or wt.path)

  local function apply(force)
    git.destroy_worktree(repo, wt, force, function(ok, err, branch_err)
      if not ok then
        vim.notify('[gitsgraph] destroy failed for ' .. label .. ': ' ..
                   (err or ''), vim.log.levels.ERROR)
        return
      end
      if branch_err then
        vim.notify('[gitsgraph] worktree removed; branch delete failed: ' ..
                   branch_err, vim.log.levels.WARN)
      else
        local what = wt.branch and (wt.path .. ' + branch ' .. wt.branch)
                                or  wt.path
        vim.notify('[gitsgraph] destroyed ' .. what, vim.log.levels.INFO)
      end
      -- If the destroyed path was the sample_worktree, rebind it so a
      -- subsequent select_repo() doesn't chdir into a dead path.
      if repo.sample_worktree == wt.path then
        local live = git.list_worktrees(repo.common_dir)
        repo.sample_worktree = live[1] and live[1].path or nil
      end
      render_left()
    end)
  end

  local d = git.worktree_dirty(wt)
  if d.dirty then
    local prompt = string.format(
      '%s has %d uncommitted change(s) — force destroy worktree + branch?',
      label, d.dirty_count)
    vim.ui.select({ 'Force destroy', 'Cancel' }, { prompt = prompt },
      function(choice)
        if choice == 'Force destroy' then apply(true) end
      end)
    return
  end

  local prompt = wt.branch
    and ('Destroy worktree ' .. wt.path .. ' and local branch ' .. wt.branch .. '?')
    or  ('Destroy worktree ' .. wt.path .. '?')
  vim.ui.select({ 'Destroy', 'Cancel' }, { prompt = prompt }, function(choice)
    if choice == 'Destroy' then apply(false) end
  end)
end

local function destroy_at_cursor()
  if not state.left_win or vim.api.nvim_get_current_win() ~= state.left_win then
    vim.notify('[gitsgraph] move to a worktree row in the repo pane to destroy',
               vim.log.levels.WARN)
    return
  end
  local row = vim.api.nvim_win_get_cursor(state.left_win)[1]
  local hit = state.line_map[row]
  if not hit or hit.kind ~= 'worktree' then
    vim.notify('[gitsgraph] D destroys a worktree — select a worktree row',
               vim.log.levels.WARN)
    return
  end
  destroy_worktree_at(hit.repo_idx, hit.worktree)
end

-- Dispatch `p` based on cursor row (left pane) or fall back to the
-- selected repo's worktrees (right / preview panes, no row context).
local function pull_at_cursor()
  local cur = vim.api.nvim_get_current_win()
  if cur == state.left_win then
    local row = vim.api.nvim_win_get_cursor(state.left_win)[1]
    local hit = state.line_map[row]
    if not hit then return end
    if hit.kind == 'repo' then
      pull_repo_at(hit.repo_idx)
    elseif hit.kind == 'worktree' then
      local repo = state.repos[hit.repo_idx]
      if repo then pull_one(repo, hit.worktree) end
    end
  else
    if state.selected then pull_repo_at(state.selected) end
  end
end

-- ---------------------------------------------------------------------
-- bind keys on the gitgraph buffer (after each draw)
-- ---------------------------------------------------------------------

local function bind_right_pane_keys()
  if not (state.right_win and vim.api.nvim_win_is_valid(state.right_win)) then
    return
  end
  local buf = vim.api.nvim_win_get_buf(state.right_win)
  local function map(lhs, fn, desc)
    vim.keymap.set('n', lhs, fn,
      { buffer = buf, silent = true, nowait = true, desc = desc })
  end
  map('<Tab>',   function() cycle('forward')  end, 'gitsgraph: cycle pane')
  map('<S-Tab>', function() cycle('backward') end, 'gitsgraph: cycle pane back')
  map('f',       fetch_selected,                   'gitsgraph: fetch selected repo')
  map('F',       fetch_all,                        'gitsgraph: fetch all repos')
  map('p',       pull_at_cursor,                   'gitsgraph: pull worktree(s)')
  map('q',       function() M.close() end,         'gitsgraph: close')
end

local function bind_preview_keys()
  if not (state.preview_buf and vim.api.nvim_buf_is_valid(state.preview_buf)) then
    return
  end
  local function map(lhs, fn, desc)
    vim.keymap.set('n', lhs, fn,
      { buffer = state.preview_buf, silent = true, nowait = true, desc = desc })
  end
  map('<Tab>',   function() cycle('forward')  end, 'gitsgraph: cycle pane')
  map('<S-Tab>', function() cycle('backward') end, 'gitsgraph: cycle pane back')
  map('f',       fetch_selected,                   'gitsgraph: fetch selected repo')
  map('F',       fetch_all,                        'gitsgraph: fetch all repos')
  map('p',       pull_at_cursor,                   'gitsgraph: pull worktree(s)')
  map('q',       function() M.close() end,         'gitsgraph: close')
end

-- ---------------------------------------------------------------------
-- repo selection / drawing
-- ---------------------------------------------------------------------

-- Assigns to the forward-declared `select_repo` above; no `local` here.
function select_repo(idx)
  local entry = state.repos[idx]
  if not entry then return end
  state.selected = idx

  -- Per-repo cache hygiene; avoids stale stat output if hashes happen
  -- to collide across repos in the cache key (they shouldn't, but).
  preview.clear_cache()
  if state.preview_buf then preview.clear_buffer(state.preview_buf) end

  configure_gitgraph_for(entry)

  if not (state.right_win and vim.api.nvim_win_is_valid(state.right_win)) then
    return
  end
  vim.api.nvim_set_current_win(state.right_win)

  local target = entry.sample_worktree or vim.fn.fnamemodify(entry.common_dir, ':h')
  local prev_cwd
  local ok = pcall(function() prev_cwd = vim.fn.chdir(target) end)
  if not ok or not prev_cwd then
    vim.notify('[gitsgraph] failed to chdir to ' .. target, vim.log.levels.ERROR)
    return
  end

  local draw_ok, draw_err = pcall(function()
    require('gitgraph').draw({}, {
      all       = config.values.all,
      max_count = config.values.max_count,
    })
  end)

  if prev_cwd and prev_cwd ~= '' then
    pcall(vim.fn.chdir, prev_cwd)
  end

  if not draw_ok then
    vim.notify('[gitsgraph] draw failed: ' .. tostring(draw_err),
               vim.log.levels.ERROR)
    return
  end

  bind_right_pane_keys()
  setup_preview_autocmd(entry)

  pcall(vim.api.nvim_win_set_config, state.right_win, {
    title = ' Graph: ' .. entry.label .. ' ',
    title_pos = 'left',
  })

  -- Prime the preview with the cursor's current commit.
  if state.preview_buf then
    preview.update(state.preview_buf, entry, current_commit_hash())
  end

  render_left()
  focus_left()

  -- Park the cursor on the newly-selected repo's header row. After render,
  -- only the selected repo expands, so prior repos contribute exactly one
  -- row each: the row is HEADER_LINES + idx.
  if state.left_win and vim.api.nvim_win_is_valid(state.left_win) then
    pcall(vim.api.nvim_win_set_cursor, state.left_win,
          { HEADER_LINES + idx, 0 })
  end
end

-- ---------------------------------------------------------------------
-- float layout
-- ---------------------------------------------------------------------

local function compute_layout()
  local cfg     = config.values
  local cols    = vim.o.columns
  local lines   = vim.o.lines - vim.o.cmdheight - 1
  local outer_w = math.min(math.floor(cols * cfg.width_pct),
                           cfg.panel_max_width or math.huge)
  local outer_h = math.floor(lines * cfg.height_pct)
  local row     = math.floor((lines - outer_h) / 2)
  local col     = math.floor((cols  - outer_w) / 2)
  local left_w  = math.min(cfg.left_width, math.floor(outer_w * 0.4))

  local inner_w = outer_w - 2  -- bg float border eats 2 cols
  local inner_h = outer_h - 2
  -- Reserve one row at the bottom for the footer keybinding strip.
  local pane_h  = inner_h - 1

  -- Preview sizing: scale with available width, capped at preview_width
  -- and floored at preview_min_width. Two 1-col gutters between
  -- left | middle | preview.
  --   available = inner - left - min_middle - 2
  --   preview   = min(preview_width, available)
  --   if preview < preview_min_width → drop preview, fall back to 2-pane.
  local preview_w    = 0
  local middle_w
  local want_preview = (cfg.preview_width or 0) > 0

  if want_preview then
    local available = inner_w - left_w - cfg.preview_min_middle - 2
    preview_w = math.min(cfg.preview_width, math.max(0, available))
    if preview_w < (cfg.preview_min_width or 0) then
      preview_w = 0
    end
  end

  if preview_w > 0 then
    middle_w = inner_w - left_w - preview_w - 2
  else
    middle_w = inner_w - left_w - 1
  end

  local layout = {
    bg     = { row = row,     col = col,                  width = outer_w, height = outer_h },
    left   = { row = row + 1, col = col + 1,              width = left_w,  height = pane_h },
    middle = { row = row + 1, col = col + 1 + left_w + 1, width = middle_w, height = pane_h },
    footer = {
      row    = row + 1 + pane_h,
      col    = col + 1,
      width  = inner_w,
      height = 1,
    },
  }
  if preview_w > 0 then
    layout.preview = {
      row    = row + 1,
      col    = col + 1 + left_w + 1 + middle_w + 1,
      width  = preview_w,
      height = pane_h,
    }
  end
  return layout
end

-- ---------------------------------------------------------------------
-- footer keybinding strip
-- ---------------------------------------------------------------------

local FOOTER_HELP = ' <Tab> cycle • <CR> diff • 1-9 repo • f fetch • F fetch all • p pull • D destroy wt • r rescan • q close'

local function open_float(buf, opts)
  return vim.api.nvim_open_win(buf, false, opts)
end

local function bind_left_keys()
  local function map(lhs, fn, desc)
    vim.keymap.set('n', lhs, fn,
      { buffer = state.left_buf, silent = true, nowait = true, desc = desc })
  end
  map('q',       function() M.close() end,         'gitsgraph: close')
  map('<Esc>',   function() M.close() end,         'gitsgraph: close')
  map('r',       function() M.refresh() end,       'gitsgraph: rescan')
  map('<Tab>',   function() cycle('forward')  end, 'gitsgraph: cycle pane')
  map('<S-Tab>', function() cycle('backward') end, 'gitsgraph: cycle pane back')
  map('f',       fetch_selected,                   'gitsgraph: fetch selected repo')
  map('F',       fetch_all,                        'gitsgraph: fetch all repos')
  map('p',       pull_at_cursor,                   'gitsgraph: pull worktree(s)')
  map('D',       destroy_at_cursor,                'gitsgraph: destroy worktree + local branch')
  map('<CR>',    function()
    if not state.left_win or not vim.api.nvim_win_is_valid(state.left_win) then return end
    local row = vim.api.nvim_win_get_cursor(state.left_win)[1]
    local hit = state.line_map[row]
    -- Only repo rows are actionable; worktree rows are read-only listings
    -- under the currently-selected repo (header rows are unmapped → nil).
    if hit and hit.kind == 'repo' then select_repo(hit.repo_idx) end
  end, 'gitsgraph: select repo at cursor')
  for i = 1, math.min(9, #state.repos) do
    map(tostring(i), function() select_repo(i) end,
      'gitsgraph: select repo ' .. i)
  end
end

local function setup_close_autocmds()
  state.augroup = vim.api.nvim_create_augroup('GitsGraphPanel', { clear = true })
  vim.api.nvim_create_autocmd('WinClosed', {
    group = state.augroup,
    callback = function(ev)
      local closed = tonumber(ev.match)
      if closed == state.left_win
         or closed == state.right_win
         or closed == state.preview_win
         or closed == state.footer_win
         or closed == state.bg_win
      then
        vim.schedule(M.close)
      end
    end,
  })
end

-- ---------------------------------------------------------------------
-- public API
-- ---------------------------------------------------------------------

function M.is_open()
  return state.left_win ~= nil and vim.api.nvim_win_is_valid(state.left_win)
end

function M.set_root(path)
  state.root = vim.fn.fnamemodify(path or vim.fn.getcwd(), ':p'):gsub('/+$', '')
  if M.is_open() then M.refresh() end
end

function M.open()
  if M.is_open() then
    focus_left()
    return
  end

  local cfg = config.values
  if not state.root then
    state.root = vim.fn.fnamemodify(cfg.root or vim.fn.getcwd(), ':p'):gsub('/+$', '')
  end

  local found = repos.discover(state.root, cfg.max_depth, cfg.skip_dirs)
  if #found == 0 then
    vim.notify('[gitsgraph] no git repositories found under ' .. state.root,
               vim.log.levels.WARN)
    return
  end
  state.repos = found
  state.selected = nil

  local layout = compute_layout()

  -- Background panel.
  state.bg_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_option_value('buftype',   'nofile', { buf = state.bg_buf })
  vim.api.nvim_set_option_value('bufhidden', 'wipe',   { buf = state.bg_buf })
  state.bg_win = open_float(state.bg_buf, {
    relative  = 'editor',
    row       = layout.bg.row,
    col       = layout.bg.col,
    width     = layout.bg.width - 2,
    height    = layout.bg.height - 2,
    style     = 'minimal',
    border    = cfg.border,
    title     = ' gitsgraph ',
    title_pos = 'center',
    focusable = false,
    zindex    = 10,
  })
  vim.api.nvim_set_option_value('winhighlight',
    'Normal:NormalFloat,FloatBorder:FloatBorder', { win = state.bg_win })

  -- Left pane.
  state.left_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_option_value('buftype',   'nofile',    { buf = state.left_buf })
  vim.api.nvim_set_option_value('bufhidden', 'wipe',      { buf = state.left_buf })
  vim.api.nvim_set_option_value('swapfile',  false,       { buf = state.left_buf })
  vim.api.nvim_set_option_value('filetype',  'gitsgraph', { buf = state.left_buf })
  pcall(vim.api.nvim_buf_set_name, state.left_buf, 'gitsgraph://repos')
  state.left_win = open_float(state.left_buf, {
    relative = 'editor',
    row      = layout.left.row,
    col      = layout.left.col,
    width    = layout.left.width,
    height   = layout.left.height,
    style    = 'minimal',
    border   = 'none',
    zindex   = 20,
  })
  vim.api.nvim_set_option_value('cursorline', true,  { win = state.left_win })
  vim.api.nvim_set_option_value('wrap',       false, { win = state.left_win })
  vim.api.nvim_set_option_value('winhighlight',
    'Normal:NormalFloat,CursorLine:Visual', { win = state.left_win })

  -- Middle pane (graph).
  state.right_buf_seed = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_option_value('buftype',   'nofile', { buf = state.right_buf_seed })
  vim.api.nvim_set_option_value('bufhidden', 'wipe',   { buf = state.right_buf_seed })
  state.right_win = open_float(state.right_buf_seed, {
    relative  = 'editor',
    row       = layout.middle.row,
    col       = layout.middle.col,
    width     = layout.middle.width,
    height    = layout.middle.height,
    style     = 'minimal',
    border    = { '', '', '', '│', '', '', '', '│' },
    zindex    = 20,
    title     = ' Graph ',
    title_pos = 'left',
  })
  vim.api.nvim_set_option_value('winhighlight',
    'Normal:NormalFloat,FloatBorder:FloatBorder', { win = state.right_win })

  -- Right pane (preview), if it fits.
  if layout.preview then
    state.preview_buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_set_option_value('buftype',   'nofile', { buf = state.preview_buf })
    vim.api.nvim_set_option_value('bufhidden', 'wipe',   { buf = state.preview_buf })
    vim.api.nvim_set_option_value('filetype',  'git',    { buf = state.preview_buf })
    state.preview_win = open_float(state.preview_buf, {
      relative  = 'editor',
      row       = layout.preview.row,
      col       = layout.preview.col,
      width     = layout.preview.width,
      height    = layout.preview.height,
      style     = 'minimal',
      border    = { '', '', '', '', '', '', '', '│' },
      zindex    = 20,
      title     = ' Preview ',
      title_pos = 'left',
    })
    -- Wrap so long commit messages flow inside a narrow preview pane
    -- instead of getting truncated. The stat list is fine wrapped too —
    -- file paths just spill onto the next line.
    vim.api.nvim_set_option_value('wrap', true, { win = state.preview_win })
    vim.api.nvim_set_option_value('linebreak', true, { win = state.preview_win })
    vim.api.nvim_set_option_value('winhighlight',
      'Normal:NormalFloat,FloatBorder:FloatBorder', { win = state.preview_win })
    bind_preview_keys()
  end

  -- Footer strip: 1-row floating window at the bottom of the panel
  -- showing the keybindings.
  state.footer_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_option_value('buftype',   'nofile', { buf = state.footer_buf })
  vim.api.nvim_set_option_value('bufhidden', 'wipe',   { buf = state.footer_buf })
  vim.api.nvim_buf_set_lines(state.footer_buf, 0, -1, false, { FOOTER_HELP })
  vim.api.nvim_set_option_value('modifiable', false, { buf = state.footer_buf })
  state.footer_win = open_float(state.footer_buf, {
    relative  = 'editor',
    row       = layout.footer.row,
    col       = layout.footer.col,
    width     = layout.footer.width,
    height    = layout.footer.height,
    style     = 'minimal',
    border    = 'none',
    focusable = false,
    zindex    = 25,
  })
  vim.api.nvim_set_option_value('wrap', false, { win = state.footer_win })
  vim.api.nvim_set_option_value('winhighlight',
    'Normal:NonText', { win = state.footer_win })

  vim.api.nvim_set_current_win(state.left_win)
  bind_left_keys()
  setup_close_autocmds()
  render_left()

  select_repo(1)
  if state.left_win and vim.api.nvim_win_is_valid(state.left_win) then
    pcall(vim.api.nvim_win_set_cursor, state.left_win, { HEADER_LINES + 1, 0 })
  end
end

function M.close()
  if state.preview_timer then
    pcall(function() state.preview_timer:stop(); state.preview_timer:close() end)
    state.preview_timer = nil
  end
  if state.augroup then
    pcall(vim.api.nvim_del_augroup_by_id, state.augroup)
    state.augroup = nil
  end
  for _, w in ipairs({
    state.left_win, state.right_win, state.preview_win,
    state.footer_win, state.bg_win,
  }) do
    if w and vim.api.nvim_win_is_valid(w) then
      pcall(vim.api.nvim_win_close, w, true)
    end
  end
  preview.clear_cache()
  state.left_buf       = nil
  state.left_win       = nil
  state.right_win      = nil
  state.right_buf_seed = nil
  state.preview_buf    = nil
  state.preview_win    = nil
  state.footer_buf     = nil
  state.footer_win     = nil
  state.bg_buf         = nil
  state.bg_win         = nil
  state.selected       = nil
  state.repos          = {}
  state.fetching       = {}
  state.line_map       = {}
  -- state.root preserved across close (snap-to-first-mount).
end

function M.refresh()
  M.close()
  M.open()
end

function M.toggle()
  if M.is_open() then M.close() else M.open() end
end

return M
