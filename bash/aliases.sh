#!/usr/bin/env bash

## git

# NOTE: this one might shadow ghostscript
alias gs='git status'
alias glast='git log -n 1 -p -v'
alias gd='git diff'

## general
alias sizeof='du -h -d 0'
alias ls='ls --color'
alias l='ls'

## nix
alias nix-search='nix search nixpkgs'

## dotenvx
alias dx='dotenvx'
alias dxr='dotenvx run'

## k8s
alias kubectl='kubecolor'
alias k='kubecolor'
