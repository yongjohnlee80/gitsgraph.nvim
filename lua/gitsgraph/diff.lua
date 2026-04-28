-- gitsgraph.nvim — float-based diff viewer.
--
-- Default <CR>-on-commit handler. Runs `git show <hash>` (or
-- `git diff <from>~1..<to>` for a visual range) against the active
-- repo's bare via `--git-dir`, dumps the output into a scratch buffer
-- with filetype=git for syntax highlighting, and shows it as a float
-- layered on top of the panel. q / <Esc> dismiss; the panel
-- underneath is untouched.
--
-- Keeps cwd alone — every git invocation is `--git-dir`-scoped.

local M = {}

local config = require('gitsgraph.config')

---@param repo {common_dir: string, sample_worktree: string?}
---@param args string[]
---@return string[]?  lines
---@return string?    error message on failure
local function run_git(repo, args)
  local cmd = { 'git', '--git-dir=' .. repo.common_dir }
  vim.list_extend(cmd, args)
  local out = vim.fn.systemlist(cmd)
  if vim.v.shell_error ~= 0 then
    return nil, table.concat(out, '\n')
  end
  return out
end

local function open_diff_float(title, lines)
  local cfg = config.values
  local cols = vim.o.columns
  local rows = vim.o.lines - vim.o.cmdheight - 1
  local w = math.floor(cols * cfg.diff_width_pct)
  local h = math.floor(rows * cfg.diff_height_pct)
  local row = math.floor((rows - h) / 2)
  local col = math.floor((cols - w) / 2)

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_set_option_value('modifiable', false, { buf = buf })
  vim.api.nvim_set_option_value('buftype',    'nofile', { buf = buf })
  vim.api.nvim_set_option_value('bufhidden',  'wipe',   { buf = buf })
  vim.api.nvim_set_option_value('filetype',   'git',    { buf = buf })

  local win = vim.api.nvim_open_win(buf, true, {
    relative  = 'editor',
    row       = row,
    col       = col,
    width     = w - 2,
    height    = h - 2,
    style     = 'minimal',
    border    = cfg.border,
    title     = ' ' .. title .. ' ',
    title_pos = 'center',
    -- zindex above the panel (panel uses 10/20).
    zindex    = 50,
  })
  vim.api.nvim_set_option_value('winhighlight',
    'Normal:NormalFloat,FloatBorder:FloatBorder', { win = win })
  -- Wrapped diffs are unreadable; let the user :horizontal-scroll if needed.
  vim.api.nvim_set_option_value('wrap', false, { win = win })
  -- Cursor at the top so the commit metadata header is visible.
  pcall(vim.api.nvim_win_set_cursor, win, { 1, 0 })

  local function close()
    if vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
  end
  local opts = { buffer = buf, silent = true, nowait = true }
  vim.keymap.set('n', 'q',     close, opts)
  vim.keymap.set('n', '<Esc>', close, opts)
end

---@param repo  {common_dir: string, label: string, sample_worktree: string?}
---@param commit {hash: string}
function M.show_commit(repo, commit)
  local lines, err = run_git(repo, { 'show', '--no-color', commit.hash })
  if not lines then
    vim.notify('[gitsgraph] git show failed: ' .. (err or '?'),
               vim.log.levels.ERROR)
    return
  end
  local short = commit.hash:sub(1, 12)
  open_diff_float(string.format('Diff: %s — %s', short, repo.label), lines)
end

---@param repo {common_dir: string, label: string, sample_worktree: string?}
---@param from {hash: string}
---@param to   {hash: string}
function M.show_range(repo, from, to)
  local range = from.hash .. '~1..' .. to.hash
  local lines, err = run_git(repo, { 'diff', '--no-color', range })
  if not lines then
    vim.notify('[gitsgraph] git diff failed: ' .. (err or '?'),
               vim.log.levels.ERROR)
    return
  end
  open_diff_float(string.format('Diff: %s..%s — %s',
                  from.hash:sub(1, 8), to.hash:sub(1, 8), repo.label), lines)
end

return M
