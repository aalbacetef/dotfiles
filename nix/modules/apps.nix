{sysPkgs}: let
  devopsAndInfra = with sysPkgs; [
    ansible
    ansible-lint
    act
    circleci-cli
    doctl
    gh
    glab
    gitlab-ci-local
    kustomize
    terraform
    pgcli
    sqlfluff
    lima
    k9s
    kubie
    kubectl
    kubecolor
  ];

  apps = with sysPkgs; [
    brave
    emacs
    helix
    meld
    neovim
    obsidian
    octaveFull
    pcsx2
    ranger
  ];

  cliTools = with sysPkgs; [
    # general CLI tools
    alacritty
    asciidoctor
    bitwarden-cli
    bws
    btop
    bun
    devenv
    doggo
    fish
    glow
    http-server
    httpie
    jq
    lynx
    macchina
    minio-client
    moor # pager, replaces less
    nushell
    rclone
    stripe-cli
    tmux
    tree-sitter
    yq
    zellij
  ];

  networkAndSecurity = with sysPkgs; [
    assetfinder
    netcat
    nmap
    nmap-formatter
    semgrep
    subfinder
    testssl
    thc-hydra
  ];

  generalDevTools = with sysPkgs; [
    ## solana dev environment
    anchor
    solana-cli
    surfpool

    ## stellar dev environment
    stellar-cli

    ## evm
    foundry
    go-ethereum

    ## dev tools
    air
    dotenvx
    goose
    sqlc
    web-ext
    wrk
    ngrok
    frp

    # k8s 
    kubernetes-helm
  ];

  ai = with sysPkgs; [
    crush
    ollama
    opencode
    llama-cpp
    llama-swap
    koboldcpp
    sillytavern
    hindsight-api-slim
    hindsight-cli
  ];

  multimediaAndStreaming = with sysPkgs; [
    ffmpeg
    jellyfin
    mangayomi
    mpv
    vlc
  ];
in
  devopsAndInfra ++ apps ++ cliTools ++ networkAndSecurity ++ generalDevTools ++ ai ++ multimediaAndStreaming
