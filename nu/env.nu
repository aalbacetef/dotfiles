# env.nu — environment variables for nushell

# locale
$env.LANG = "en_US.UTF-8"
$env.LC_CTYPE = "es_ES.UTF-8"
$env.LC_COLLATE = "es_ES.UTF-8"
$env.LC_MESSAGES = "en_US.UTF-8"

# dotfiles root
$env.DOTFILES = ($env.HOME | path join "dotfiles")

# preferred pager
$env.PAGER = "moor"
$env.MANPAGER = "moor"

# go
let go_bin = (^go env GOPATH | str trim | path join "bin")
if ($go_bin | path exists) {
  $env.PATH = ($env.PATH | split row (char esep) | prepend $go_bin)
}

# local bin (from env.rc if present)
let envrc = ($env.DOTFILES | path join "bash" "env.rc")
if ($envrc | path exists) {
  let add_local_bin = (open $envrc | lines | parse "{key}={value}" | where key == "ADD_LOCAL_BIN" | get 0.value? | default "")
  if ($add_local_bin | is-not-empty) and ($add_local_bin | path exists) {
    $env.PATH = ($env.PATH | split row (char esep) | prepend $add_local_bin)
  }
}

# nvm / fnm
$env.NVM_DIR = ($env.HOME | path join ".nvm")

# docker / vagrant (from env.rc)
if ($envrc | path exists) {
  let docker_host = (open $envrc | lines | parse "{key}={value}" | where key == "DOCKER_HOST" | get 0.value? | default "")
  if ($docker_host | is-not-empty) {
    $env.DOCKER_HOST = $docker_host
  }

  let vagrant_home = (open $envrc | lines | parse "{key}={value}" | where key == "VAGRANT_HOME" | get 0.value? | default "")
  if ($vagrant_home | is-not-empty) {
    $env.VAGRANT_HOME = $vagrant_home
  }
}
