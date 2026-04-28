local M = {}

local config = require('gitsgraph.config')
local repos  = require('gitsgraph.repos')

---@class State
---@field tab        integer?  tabpage handle for the gitsgraph layout
---@field left_buf   integer?
---@field left_win   integer?
---@field right_win  integer?
---@field repos      table[]   { path, label }
---@field selected   integer?  index into repos
local state = {
  tab = nil, left_buf = nil, left_win = nil, right_win = nil,
  repos = {}, selected = nil,
}

local HEADER_LINES = 2

local function diffview_loaded()
  return pcall(require, 'diffview')
end

local function default_on_commit(commit, repo_path)
  if diffview_loaded() then
    vim.cmd('tabnew')
    vim.cmd('tcd ' .. vim.fn.fnameescape(repo_path))
    vim.cmd('DiffviewOpen ' .. commit.hash .. '^!')
  else
    vim.notify(string.format('[gitsgraph] %s @ %s', commit.hash, repo_path),
               vim.log.levels.INFO)
  end
end

local function default_on_range(from, to, repo_path)
  if diffview_loaded() then
    vim.cmd('tabnew')
    vim.cmd('tcd ' .. vim.fn.fnameescape(repo_path))
    vim.cmd('DiffviewOpen ' .. from.hash .. '~1..' .. to.hash)
  else
    vim.notify(string.format('[gitsgraph] %s..%s @ %s',
               from.hash, to.hash, repo_path), vim.log.levels.INFO)
  end
end

local function configure_gitgraph_for(repo_path)
  local cfg = config.values
  local user_commit = cfg.on_select_commit
  local user_range  = cfg.on_select_range_commit

  require('gitgraph').setup({
    git_cmd = 'git -C ' .. vim.fn.shellescape(repo_path),
    format = {
      timestamp = cfg.date_format,
      fields    = cfg.format_fields,
    },
    hooks = {
      on_select_commit = function(commit)
        if user_commit then user_commit(commit, repo_path)
        else default_on_commit(commit, repo_path) end
      end,
      on_select_range_commit = function(from, to)
        if user_range then user_range(from, to, repo_path)
        else default_on_range(from, to, repo_path) end
      end,
    },
  })
end

local function render_left()
  if not (state.left_buf and vim.api.nvim_buf_is_valid(state.left_buf)) then
    return
  end
  local lines = { ' Repos (' .. #state.repos .. ')', '' }
  for i, entry in ipairs(state.repos) do
    local marker = (state.selected == i) and '▶' or ' '
    local key    = (i <= 9) and tostring(i) or '·'
    lines[#lines + 1] = string.format('%s [%s] %s', marker, key, entry.label)
  end
  lines[#lines + 1] = ''
  lines[#lines + 1] = '  1-9 select   <CR> select   r rescan   q close'

  vim.api.nvim_set_option_value('modifiable', true,  { buf = state.left_buf })
  vim.api.nvim_buf_set_lines(state.left_buf, 0, -1, false, lines)
  vim.api.nvim_set_option_value('modifiable', false, { buf = state.left_buf })
end

---@param idx integer
local function select_repo(idx)
  local entry = state.repos[idx]
  if not entry then return end
  state.selected = idx

  configure_gitgraph_for(entry.path)

  if not (state.right_win and vim.api.nvim_win_is_valid(state.right_win)) then
    return
  end
  vim.api.nvim_set_current_win(state.right_win)
  require('gitgraph').draw({}, {
    all       = config.values.all,
    max_count = config.values.max_count,
  })

  render_left()
  if state.left_win and vim.api.nvim_win_is_valid(state.left_win) then
    vim.api.nvim_set_current_win(state.left_win)
  end
end

local function bind_left_keys()
  local function map(lhs, fn, desc)
    vim.keymap.set('n', lhs, fn,
      { buffer = state.left_buf, silent = true, nowait = true, desc = desc })
  end
  map('q',     function() M.close() end,           'gitsgraph: close')
  map('<Esc>', function() M.close() end,           'gitsgraph: close')
  map('r',     function() M.refresh() end,         'gitsgraph: rescan')
  map('<CR>',  function()
    local row = vim.api.nvim_win_get_cursor(state.left_win)[1]
    select_repo(row - HEADER_LINES)
  end, 'gitsgraph: select repo at cursor')
  for i = 1, math.min(9, #state.repos) do
    map(tostring(i), function() select_repo(i) end,
      'gitsgraph: select repo ' .. i)
  end
end

function M.is_open()
  return state.tab ~= nil and vim.api.nvim_tabpage_is_valid(state.tab)
end

function M.open()
  if M.is_open() then
    vim.api.nvim_set_current_tabpage(state.tab)
    if state.left_win and vim.api.nvim_win_is_valid(state.left_win) then
      vim.api.nvim_set_current_win(state.left_win)
    end
    return
  end

  local cfg  = config.values
  local root = cfg.root or vim.fn.getcwd()
  local found = repos.discover(root, cfg.max_depth, cfg.skip_dirs)
  if #found == 0 then
    vim.notify('[gitsgraph] no git repositories found under ' .. root,
               vim.log.levels.WARN)
    return
  end
  state.repos = {}
  for _, p in ipairs(found) do
    state.repos[#state.repos + 1] = { path = p, label = repos.label(p, root) }
  end

  vim.cmd('tabnew')
  state.tab = vim.api.nvim_get_current_tabpage()

  state.left_buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_option_value('buftype',   'nofile',     { buf = state.left_buf })
  vim.api.nvim_set_option_value('bufhidden', 'wipe',       { buf = state.left_buf })
  vim.api.nvim_set_option_value('swapfile',  false,        { buf = state.left_buf })
  vim.api.nvim_set_option_value('filetype',  'gitsgraph',  { buf = state.left_buf })
  vim.api.nvim_buf_set_name(state.left_buf, 'gitsgraph://repos')

  vim.api.nvim_win_set_buf(0, state.left_buf)
  state.left_win = vim.api.nvim_get_current_win()
  vim.api.nvim_set_option_value('number',          false, { win = state.left_win })
  vim.api.nvim_set_option_value('relativenumber',  false, { win = state.left_win })
  vim.api.nvim_set_option_value('wrap',            false, { win = state.left_win })
  vim.api.nvim_set_option_value('signcolumn',      'no',  { win = state.left_win })
  vim.api.nvim_set_option_value('cursorline',      true,  { win = state.left_win })

  vim.cmd('rightbelow vnew')
  state.right_win = vim.api.nvim_get_current_win()

  vim.api.nvim_win_set_width(state.left_win, cfg.left_width)
  vim.api.nvim_set_option_value('winfixwidth', true, { win = state.left_win })

  vim.api.nvim_set_current_win(state.left_win)
  bind_left_keys()
  render_left()

  -- Auto-select first repo so the right pane is populated immediately.
  select_repo(1)
  -- Place cursor on first repo entry.
  if state.left_win and vim.api.nvim_win_is_valid(state.left_win) then
    pcall(vim.api.nvim_win_set_cursor, state.left_win, { HEADER_LINES + 1, 0 })
  end
end

function M.close()
  if state.tab and vim.api.nvim_tabpage_is_valid(state.tab) then
    -- Closing the tab disposes both windows in one shot.
    pcall(vim.cmd, 'tabclose ' .. vim.api.nvim_tabpage_get_number(state.tab))
  end
  state.tab       = nil
  state.left_buf  = nil
  state.left_win  = nil
  state.right_win = nil
  state.selected  = nil
  state.repos     = {}
end

function M.refresh()
  M.close()
  M.open()
end

function M.toggle()
  if M.is_open() then M.close() else M.open() end
end

return M
