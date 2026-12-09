#!/usr/bin/env bash

steam() {
  flatpak run com.valvesoftware.Steam -system-composer
}

telegram() {
  flatpak run org.telegram.desktop
}

# podman-isolated Nous Research Hermes Agent management helper
source_if_exists "$DOTFILES/bash/helpers/hermes.sh"

# YAML-driven Vagrant dev VM helper (hermes-box-vm / hb-vm)
source_if_exists "$DOTFILES/bash/helpers/hermes-vm.sh"
