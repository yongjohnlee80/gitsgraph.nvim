if vim.g.loaded_gitsgraph == 1 then return end
vim.g.loaded_gitsgraph = 1

vim.api.nvim_create_user_command('GitsGraph', function()
  require('gitsgraph').open()
end, { desc = 'gitsgraph: open multi-repo git graph' })

vim.api.nvim_create_user_command('GitsGraphClose', function()
  require('gitsgraph').close()
end, { desc = 'gitsgraph: close the dashboard' })

vim.api.nvim_create_user_command('GitsGraphToggle', function()
  require('gitsgraph').toggle()
end, { desc = 'gitsgraph: toggle the dashboard' })

vim.api.nvim_create_user_command('GitsGraphRefresh', function()
  require('gitsgraph').refresh()
end, { desc = 'gitsgraph: rescan repos and reopen' })
