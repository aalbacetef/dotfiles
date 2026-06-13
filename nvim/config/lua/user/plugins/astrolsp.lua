return {
  "AstroNvim/astrolsp",
  opts = {
    servers = {
      "astro-language-server",
      "autotools-language-server",
      "bash-language-server",
      "clangd",
      "css-lsp",
      "cue",
      "dhall-lsp",
      "docker-language-server",
      "elixir-ls",
      "golangci-lint",
      "gopls",
      "html-lsp",
      "hyprls",
      "kdlfmt",
      "lua_ls",
      "marksman",
      "nickel-lang-lsp",
      "oxfmt",
      "oxlint",
      "pkl-lsp",
      "pyright",
      "ruff",
      "rust-analyzer",
      "sqlfluff",
      "svelte-language-server",
      "terraform-ls",
      "ts_ls",
      "tsp-server",
      "vtsls",
      "vue_ls",
      "yaml-language-server",
      "zls",
    },
    features = {
      -- enable/disable codelens refresh on start
      codelens = true, 
      -- enable/disable inlay hints on start
      inlay_hints = true, 
      -- enable/disable inline completion capabilities (Neovim v0.12+ ONLY)
      inline_completion = true, 
      -- enable/disable linked editing range capabilities (Neovim v0.12+ ONLY)
      linked_editing_range = false, 
      -- enable/disable semantic token highlighting
      semantic_tokens = true, 
      -- enable/disable automatic signature help
      signature_help = false, 
    },
  }
}
