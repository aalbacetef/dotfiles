-- Noir language support: syntax highlighting + `nargo lsp`.
-- The plugin starts the LSP itself from its ftplugin, so nothing is needed in
-- astrolsp/lspconfig/mason; only `nargo` must be reachable on PATH.
return {
  "noir-lang/noir-nvim",
  init = function()
    -- nargo lives in ~/.nargo/bin, which is not always exported into Neovim's
    -- PATH. Add it at load time, before the plugin's ftplugin calls `nargo lsp`.
    local bin = vim.fn.expand "~/.nargo/bin"
    if vim.fn.isdirectory(bin) == 1 and not (":" .. vim.env.PATH .. ":"):find(":" .. bin .. ":", 1, true) then
      vim.env.PATH = bin .. ":" .. vim.env.PATH
    end

    -- AstroNvim runs filetype detection twice for a buffer, so the plugin's
    -- ftplugin starts a second `nargo lsp` client. Stop the newer duplicate.
    local group = vim.api.nvim_create_augroup("user_noir_nvim", { clear = true })
    vim.api.nvim_create_autocmd("LspAttach", {
      group = group,
      callback = function(args)
        local client = vim.lsp.get_client_by_id(args.data.client_id)
        if not client or client.name ~= "nargo" then return end
        for _, other in ipairs(vim.lsp.get_clients { bufnr = args.buf, name = "nargo" }) do
          if other.id < client.id then
            vim.schedule(function()
              if client:is_stopped() then return end
              client:stop()
            end)
            break
          end
        end
      end,
    })
  end,
  opts = {},
}
