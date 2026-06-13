#!/usr/bin/env bash

steam() {
  flatpak run com.valvesoftware.Steam -system-composer
}

telegram() {
  flatpak run org.telegram.desktop
}
