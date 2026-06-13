return {
  "AstroNvim/astrocore",
  ---@type AstroCoreOpts
  opts = {
    -- Configuration of treesitter features in Neovim
    treesitter = {
      highlight = true,
      indent = true,
      ensure_installed = {},
      auto_install = false, -- Disable auto-install; grammars are managed by Nix
    },
  },
}
