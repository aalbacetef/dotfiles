return {
  'echasnovski/mini.map',
  version = false, 
  config = function()
    local minimap = require('mini.map')
    minimap.setup({
      integration = {
        minimap.gen_integration.builtin_search(),
        minimap.gen_integration.gitsigns(),
        minimap.gen_integration.diagnostic(),
      },
      symbols = {
        encode = minimap.gen_encode_symbols.dot('4x2'), 
      },
      window = {
        side = 'right',
        width = 16, 
        winblend = 10, 
      }
    })

    -- Toggle with <space>mm
    vim.keymap.set('n', '<leader>mm', minimap.toggle, { desc = "Toggle Minimap" })
  end,
}
