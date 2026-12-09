{
  sysPkgs,
  # roc,
}: let
  rust-toolchain = sysPkgs.rust-bin.stable.latest.default.override {
    extensions = [
      "rust-src"
      "rust-analyzer"
    ];
  };

  goimports = sysPkgs:
    sysPkgs.buildGoModule {
      pname = "goimports";
      version = "commit--nov-26-2025";

      src = sysPkgs.fetchFromGitHub {
        owner = "golang";
        repo = "tools";
        rev = "d32ec344545c517da66ce368d0298ed9655d27ac";
        hash = "sha256-UGT9mUW0xu8Z+w0FgQsuqT5Gc7NP5WrEdVU2gj0BtfA=";
      };

      subPackages = ["cmd/goimports"];
      vendorHash = "sha256-FVtHrFgxgDBAfU4x4+zANNhGa3pfsh3XgEQaQYdV1Bs=";
    };

  langs = with sysPkgs; [
    ammonite
    dhall
    dotnet-sdk_8
    elixir
    fnm
    fsharp
    lua
    luarocks
    nickel
    ocaml
    ocamlformat
    ocamlPackages.dune_3
    ocamlPackages.odoc
    ocamlPackages.reason
    ocamlPackages.utop
    opam
    purescript
    racket
    ruby
    sbcl
    sbt
    scala
    scalafmt
    typespec
    zig_0_15

    ## python
    python313
    uv

    # roc.packages.${system}.cli

    ## golang
    go_1_27
    (goimports sysPkgs)

    ## disabled
    # julia

    # configs
    cue
    nickel

    ## evm
    solc
    # vyper

    ## rust and toolchain
    rust-toolchain
  ];

  language_servers = with sysPkgs; [
    astro-language-server
    autotools-language-server
    bash-language-server
    clang-tools # contains clangd
    cuelsp
    dhall-lsp-server
    docker-language-server
    elixir-ls
    gopls
    golangci-lint-langserver
    superhtml # temp html lang server
    hyprls
    kdlfmt
    lua-language-server
    marksman
    nls
    ocamlPackages.ocaml-lsp
    oxfmt
    oxlint
    pkl-lsp
    pyright
    ruff
    vscode-solidity-server # replace solidity-ls maybe
    sqls
    svelte-language-server
    terraform-ls
    typescript-language-server
    # NOTE: disabled — vue-language-server is pinned upstream to the insecure
    # pnpm_10_34_0 (CVE-2026-55487 et al.); the secure pnpm_10 (10.34.4) triggers
    # ERR_PNPM_MISSING_TARBALL_INTEGRITY at install time. Re-enable once upstream
    # migrates it to a secure pnpm or fixes the lockfile integrity issue.
    # vue-language-server
    yaml-language-server
    zls

    metals # scala
    nil
    eslint
    vscode-langservers-extracted # css-lsp, html-lsp, etc.
  ];

  treesitter-grammars = [
    (sysPkgs.tree-sitter.withPlugins (p:
      map (item: p."tree-sitter-${item}") [
        "astro"
        "bash"
        "c"
        "css"
        "csv"
        "cue"
        "dhall"
        "dockerfile"
        "elixir"
        "fish"
        "fsharp"
        "go"
        "hcl"
        "html"
        "json"
        "kdl"
        "latex"
        "lua"
        "make"
        "markdown"
        "markdown-inline"
        "meson"
        "nickel"
        "nix"
        "ocaml"
        "ponylang"
        "python"
        "purescript"
        "rust"
        "scala"
        "scss"
        "solidity"
        "sshclientconfig"
        "svelte"
        "todotxt"
        "toml"
        "typescript"
        "typespec"
        "vhdl"
        "vue"
        "yaml"
        "zig"
      ]))
  ];

  nvim-treesitter-parsers = map (item: sysPkgs.vimPlugins.nvim-treesitter-parsers."${item}") [
    "ninja"
    "roc"
    "terraform"
  ];
in
  langs ++ language_servers ++ treesitter-grammars
