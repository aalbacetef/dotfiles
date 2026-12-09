#!/usr/bin/env bash

###############################################################################
# hermes-box vm — YAML-driven Vagrant dev VM
#
# A sibling to hermes-box (which runs the Hermes Agent in a podman container).
# This helper manages a Vagrant-managed dev VM from the same hermes-box.yml,
# so the YAML stays the single source of truth for both the agent container
# and the dev VM. The vm: block in the YAML is the config; everything else
# in the YAML is for the podman container and is ignored here.
#
# vm: keys (all optional; defaults applied for any missing key):
#   provider           virtualbox | libvirt                 (default: virtualbox)
#   box                vagrant box slug                     (default: ubuntu/jammy64)
#   box_version        pin a box version                    (default: "" → latest)
#   box_check_update   true | false                         (default: true)
#   hostname           VM hostname                          (default: hermes-dev)
#   name               VM display name                      (default: hermes-dev)
#   cpus               integer                              (default: 2)
#   memory             MB                                   (default: 4096)
#   disk_size          MB; virtualbox+libvirt; "" or empty = skip
#                      (add a second disk); default: "" (skip). Most boxes
#                      (e.g. ubuntu/jammy64) already carry a suitable root
#                      disk; adding a second empty disk can break boot, so
#                      only set this explicitly when you truly need an
#                      extra data disk.
#   ssh_user           SSH username                         (default: ubuntu)
#   ssh_password       enable password auth                 (default: "")
#   synced_folders     list of mappings (see below)         (default: [])
#   forwarded_ports    list of mappings (see below)         (default: [])
#   shell_provisioner  multi-line shell, runs once on up    (default: install xfce)
#   env                host env vars forwarded into the VM  (default: [])
#   vagrantfile_extra  raw Ruby appended to the Vagrantfile (default: "")
#
# synced_folders: each item is either:
#   - HOST_PATH                                  → mounts at
#                                                  /home/<ssh_user>/<basename>
#   - { from: HOST_PATH, to: GUEST_PATH }        → mounts at GUEST_PATH
#   - { from: HOST, to: GUEST, type: "nfs|rsync|virtualbox|smb|9p" }
#
# forwarded_ports: each item is either:
#   - GUEST_PORT                                 → host_port = guest_port
#   - { host: HOST_PORT, guest: GUEST_PORT, protocol: "tcp|udp" }
#
# State lives in $HERMES_VM_STATE_DIR (default:
# $HERMES_STATE_DIR/hermes/vm). The helper writes a generated Vagrantfile
# and config.json there, then runs vagrant from that directory.
#
# Usage:
#   hermes-box-vm [-c FILE] <subcommand> [args...]
#   hb-vm            [-c FILE] <subcommand> [args...]
#
# Subcommands:
#   up [vagrant-args...]          bring the VM up (creates on first call)
#   down | halt                   shut down (keeps disk)
#   destroy [-f]                  remove VM disk + state
#   status                        show vagrant status
#   ssh [CMD...]                  vagrant ssh (interactive or one-shot with CMD)
#   exec CMD...                   non-interactive shell command in the VM
#   ssh-config                    print SSH config (host, key, etc.)
#   provision [vagrant-args]      re-run provisioners
#   reload [vagrant-args]         halt + up
#   reboot                        graceful reboot via SSH
#   info                          print resolved effective config (JSON)
#   share PATH[:GUEST[:type]]     append a synced folder to the YAML
#   forward -p HOST:GUEST[,...]   append forwarded ports to the YAML
#   snapshot <subcmd> [args]      passthrough to `vagrant snapshot`
#   vagrant <args>...             raw passthrough to `vagrant`
#   config                        print the loaded config file path
#   help                          show this help
#
# Options (before the subcommand):
#   -c, --config FILE    hermes-box.yml to load (default: $HERMES_CONFIG /
#                        $DOTFILES/ai/hermes/hermes-box.yml)
#   -p HOST:GUEST[,...]  append forwarded ports for this run only (does not
#                        modify the YAML; merged on top of vm.forwarded_ports)
#   --provider NAME      override the provider for this run
#   --box BOX            override the box for this run
#   --box-version V      override box_version for this run
#   --cpus N             override cpus for this run
#   --memory MB          override memory for this run
#   --disk-size MB       override disk_size for this run
#   --ssh-user NAME      override ssh_user for this run
#   --ssh-key PATH       override the SSH private key path
#   --debug              print the resolved vagrant command before running
#   -h, --help           show this help
#
# `share` and `forward` mutate the YAML in place with an inline comment marker
# (`# added by 'hermes-box-vm share/forward' on YYYY-MM-DD`). To undo, edit
# the YAML.
#
# Default box: ubuntu/jammy64 (minimal Ubuntu 22.04 server image, no GUI).
# First `vagrant up` is just box download + boot — fast. shell_provisioner is
# empty by default; set it in the YAML to install a GUI on top, or point
# `box:` at a pre-baked GUI image (e.g. `pop-os/22.04`).
#
# Why uv+pyyaml and not a hand-rolled parser: hermes.sh has its own minimal
# YAML parser for the container block (no nesting). The vm: block needs full
# nested-YAML support (sub-keys + lists of maps); rather than grow the
# hand-rolled parser to handle nesting + ${VAR} expansion in two languages,
# we just parse the YAML once with PyYAML and expand env vars in the result.
# Cold-start cost is one `uv run --with pyyaml` per invocation; warm cache is
# ~50 ms which is fine for a CLI tool.
###############################################################################

# ---------------------------------------------------------------------------
# Defaults. Per-call flags and the YAML's vm: block override these. State
# defaults to $HERMES_STATE_DIR/hermes/vm so a single `rm -rf` cleans up the
# VM, the container state, and the knowledge folder together.
# ---------------------------------------------------------------------------
hermes_vm_default_provider="virtualbox"
# Minimal Ubuntu 22.04 server image — smallest official box with first-class
# VirtualBox support. The shell_provisioner below adds a usable GUI on top.
hermes_vm_default_box="ubuntu/jammy64"
hermes_vm_default_hostname="hermes-dev"
hermes_vm_default_name="hermes-dev"
hermes_vm_default_cpus=2
hermes_vm_default_memory=4096
hermes_vm_default_disk_size=""
# ubuntu/jammy64 ships a `ubuntu` user with passwordless sudo (cloud-init).
# For boxes like debian/* or generic/*, override this in the YAML.
hermes_vm_default_ssh_user="ubuntu"
hermes_vm_default_box_check_update="true"

# Note: hermes_vm_config_file and hermes_vm_state_dir are resolved at call
# time inside hermes-box-vm() so changes to HERMES_CONFIG / HERMES_STATE_DIR /
# HERMES_VM_STATE_DIR after sourcing are picked up.

# ---------------------------------------------------------------------------
# Internal helpers
# ---------------------------------------------------------------------------

hermes_vm__parse_yml() {
  # Parse a YAML file with PyYAML, expand ${VAR} and ${VAR:-default} (and a
  # leading ~ → $HOME) in every string leaf, emit JSON on stdout. PyYAML is
  # pulled in ephemerally via `uv run --with pyyaml`; if uv is missing we
  # fall back to a system python3 if it happens to have PyYAML, otherwise we
  # bail with an actionable error.
  local file="$1"
  if [[ ! -r "$file" ]]; then
    echo "null"
    return 0
  fi

  local runner
  if command -v uv >/dev/null 2>&1; then
    runner=(uv run --with pyyaml python3)
  elif command -v python3 >/dev/null 2>&1 && python3 -c "import yaml" 2>/dev/null; then
    runner=(python3)
  else
    echo "[hermes-box-vm] need 'uv' (preferred) or python3+PyYAML to parse $file" >&2
    return 1
  fi

  HOME_VAL="$HOME" "${runner[@]}" - "$file" <<'PYEOF'
import os, re, sys, json
import yaml

path = sys.argv[1]
home = os.environ.get("HOME_VAL", "")

def expand(s):
    if not isinstance(s, str):
        return s
    # ~ → HOME (only when it's the leading non-word char).
    s = re.sub(r'(?<![\w])~', home, s)
    # ${VAR} or ${VAR:-default}.
    def repl(m):
        name, default = m.group(1), m.group(2)
        if name in os.environ:
            return os.environ[name]
        if default is not None:
            return default
        return ""
    return re.sub(r'\$\{([A-Za-z_][A-Za-z0-9_]*)(?::-([^}]*))?\}', repl, s)

def walk(obj):
    if isinstance(obj, dict):
        return {k: walk(v) for k, v in obj.items()}
    if isinstance(obj, list):
        return [walk(v) for v in obj]
    return expand(obj)

with open(path) as f:
    data = yaml.safe_load(f) or {}
print(json.dumps(walk(data)))
PYEOF
}

hermes_vm__need() {
  if ! command -v vagrant >/dev/null 2>&1; then
    echo "[hermes-box-vm] vagrant was not found on PATH" >&2
    return 1
  fi
  return 0
}

hermes_vm__usage() {
  sed -n '2,/^# Why uv+pyyaml/p' "${BASH_SOURCE[0]}" |
    sed '/^# Why uv+pyyaml/d' |
    sed 's/^# \{0,1\}//' |
    sed '/^$/d'
}

hermes_vm__load_config() {
  # Read the YAML, extract the vm: block into hermes_vm_cfg_* variables. A
  # missing/unreadable config file or a missing vm: block leaves every
  # cfg_* empty/default — the caller fills in defaults later.
  #
  # Implementation note: rather than hand-parse tab-separated output (fragile
  # when YAML values contain tabs or quoted punctuation), we ask Python to
  # emit a bash-sourceable file of array appends. The only escape rules are
  # bash double-quote rules (backslash, $, ", backtick). The result is
  # sourced in this function.
  local file="$1"

  # Reset all variables to a known empty state so we never leak prior state.
  hermes_vm_cfg_provider=""
  hermes_vm_cfg_box=""
  hermes_vm_cfg_box_version=""
  hermes_vm_cfg_box_check_update=""
  hermes_vm_cfg_hostname=""
  hermes_vm_cfg_name=""
  hermes_vm_cfg_cpus=""
  hermes_vm_cfg_memory=""
  hermes_vm_cfg_disk_size=""
  hermes_vm_cfg_ssh_user=""
  hermes_vm_cfg_ssh_password=""
  hermes_vm_cfg_shell_provisioner=""
  hermes_vm_cfg_vagrantfile_extra=""
  hermes_vm_cfg_synced_from=()
  hermes_vm_cfg_synced_to=()
  hermes_vm_cfg_synced_type=()
  hermes_vm_cfg_synced_exclude=()
  hermes_vm_cfg_ports_host=()
  hermes_vm_cfg_ports_guest=()
  hermes_vm_cfg_ports_proto=()
  hermes_vm_cfg_env=()
  [[ -r "$file" ]] || return 0

  local json
  if ! json="$(hermes_vm__parse_yml "$file")"; then
    return 1
  fi
  [[ "$json" != "null" && -n "$json" ]] || return 0

  # Strip down to just the vm: block, then emit bash assignments.
  local vm_only tmp
  vm_only="$(HOME_VAL="$HOME" python3 -c '
import json, sys
d = json.loads(sys.stdin.read())
print(json.dumps(d.get("vm") or {}))
' <<<"$json")" || return 1

  tmp="$(mktemp)"
  # Pass the JSON as argv[1] (no shell expansion of its content); the python
  # body is fed via stdin from the heredoc.
  HOME_VAL="$HOME" python3 - "$vm_only" >"$tmp" <<'PYEOF'
import json, sys

vm = json.loads(sys.argv[1])

def q(s):
    """Bash-safe double-quoted string. None → empty. Escapes \\, ", $, `."""
    if s is None:
        s = ""
    s = str(s)
    s = s.replace("\\", "\\\\")
    s = s.replace('"', '\\"')
    s = s.replace("$", "\\$")
    s = s.replace("`", "\\`")
    return '"' + s + '"'

# Scalar keys.
SCALARS = (
    "provider", "box", "box_version", "box_check_update", "hostname", "name",
    "cpus", "memory", "disk_size", "ssh_user", "ssh_password",
    "shell_provisioner", "vagrantfile_extra",
)
for k in SCALARS:
    print(f"hermes_vm_cfg_{k}={q(vm.get(k, ''))}")

# env: list of strings, exported into the VM by the Vagrantfile.
for e in vm.get("env") or []:
    print(f"hermes_vm_cfg_env+=({q(e)})")

# synced_folders: list of strings (host paths) OR maps (from/to/type/exclude).
for item in vm.get("synced_folders") or []:
    if isinstance(item, str):
        print(f"hermes_vm_cfg_synced_from+=({q(item)})")
        print(f"hermes_vm_cfg_synced_to+=(\"\")")
        print(f"hermes_vm_cfg_synced_type+=(\"\")")
        print(f"hermes_vm_cfg_synced_exclude+=()")
    else:
        print(f"hermes_vm_cfg_synced_from+=({q(item.get('from', ''))})")
        print(f"hermes_vm_cfg_synced_to+=({q(item.get('to', ''))})")
        print(f"hermes_vm_cfg_synced_type+=({q(item.get('type', ''))})")
        print(f"hermes_vm_cfg_synced_exclude+=({q('|'.join(item.get('exclude') or []))})")

# forwarded_ports: list of ints/strings (guest-only) OR maps (host/guest/proto).
for item in vm.get("forwarded_ports") or []:
    if isinstance(item, (str, int)):
        print(f"hermes_vm_cfg_ports_host+=(\"\")")
        print(f"hermes_vm_cfg_ports_guest+=({q(str(item))})")
        print(f"hermes_vm_cfg_ports_proto+=({q('tcp')})")
    else:
        h = item.get("host")
        g = item.get("guest")
        p = item.get("protocol") or "tcp"
        if h is None or h == "":
            print(f"hermes_vm_cfg_ports_host+=(\"\")")
        else:
            print(f"hermes_vm_cfg_ports_host+=({q(str(h))})")
        print(f"hermes_vm_cfg_ports_guest+=({q(str(g))})")
        print(f"hermes_vm_cfg_ports_proto+=({q(p)})")
PYEOF

  # Source the assignments. Disable shellcheck's "file not followed by source"
  # warning — we use a dynamic path.
  # shellcheck disable=SC1090
  source "$tmp"
  rm -f "$tmp"
}

hermes_vm__json_str() {
  # JSON-encode a string. Uses python3 for correct escaping (handles quotes,
  # backslashes, control chars). Empty input → "".
  local s="${1-}"
  python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$s"
}

hermes_vm__json_int() {
  local v="${1-0}"
  if [[ "$v" =~ ^[0-9]+$ ]]; then
    printf '%s' "$v"
  else
    printf '0'
  fi
}

hermes_vm__json_int_or_null() {
  local v="${1-}"
  if [[ -z "$v" ]]; then
    printf 'null'
  elif [[ "$v" =~ ^[0-9]+$ ]]; then
    printf '%s' "$v"
  else
    printf 'null'
  fi
}

hermes_vm__json_bool() {
  local v="${1-true}"
  case "${v,,}" in
    false|0|no|off|"") printf 'false' ;;
    *)                  printf 'true'  ;;
  esac
}

hermes_vm__generate() {
  # Emit config.json (the Vagrantfile reads it) and the Vagrantfile itself
  # into the VM state dir. Idempotent: every invocation rewrites both files
  # from the in-memory config so flag overrides always win.
  local cfg_json="$1"
  local vf_path="$2"
  local provider="$3"
  local box="$4"
  local box_version="$5"
  local box_check_update="$6"
  local hostname="$7"
  local name="$8"
  local cpus="$9"
  local memory="${10}"
  local disk_size="${11}"
  local ssh_user="${12}"
  local ssh_password="${13}"
  local shell_provisioner="${14}"
  local vagrantfile_extra="${15}"
  local ssh_key="${16}"

  mkdir -p "$(dirname "$cfg_json")" "$(dirname "$vf_path")"

  # Build config.json with bash printf so we don't depend on jq. The
  # structure mirrors the YAML's vm: block + resolved defaults.
  {
    printf '{\n'
    printf '  "provider": %s,\n'            "$(hermes_vm__json_str "$provider")"
    printf '  "box": %s,\n'                 "$(hermes_vm__json_str "$box")"
    printf '  "box_version": %s,\n'         "$(hermes_vm__json_str "$box_version")"
    printf '  "box_check_update": %s,\n'    "$(hermes_vm__json_bool "$box_check_update")"
    printf '  "hostname": %s,\n'            "$(hermes_vm__json_str "$hostname")"
    printf '  "name": %s,\n'                "$(hermes_vm__json_str "$name")"
    printf '  "cpus": %s,\n'                "$(hermes_vm__json_int "$cpus")"
    printf '  "memory": %s,\n'              "$(hermes_vm__json_int "$memory")"
    printf '  "disk_size": %s,\n'           "$(hermes_vm__json_int_or_null "$disk_size")"
    printf '  "ssh_user": %s,\n'            "$(hermes_vm__json_str "$ssh_user")"
    printf '  "ssh_password": %s,\n'        "$(hermes_vm__json_str "$ssh_password")"
    printf '  "shell_provisioner": %s,\n'   "$(hermes_vm__json_str "$shell_provisioner")"
    printf '  "ssh_key": %s,\n'             "$(hermes_vm__json_str "$ssh_key")"
    printf '  "env": [\n'
    local i first=1
    for e in "${hermes_vm_cfg_env[@]}"; do
      if ((first)); then first=0; else printf ',\n'; fi
      printf '    %s' "$(hermes_vm__json_str "$e")"
    done
    printf '\n  ],\n'
    printf '  "synced_folders": [\n'
    first=1
    for ((i = 0; i < ${#hermes_vm_cfg_synced_from[@]}; i++)); do
      if ((first)); then first=0; else printf ',\n'; fi
      printf '    { "from": %s, "to": %s, "type": %s' \
        "$(hermes_vm__json_str "${hermes_vm_cfg_synced_from[$i]}")" \
        "$(hermes_vm__json_str "${hermes_vm_cfg_synced_to[$i]}")" \
        "$(hermes_vm__json_str "${hermes_vm_cfg_synced_type[$i]}")"
      local excl="${hermes_vm_cfg_synced_exclude[$i]:-}"
      if [[ -n "$excl" ]]; then
        printf ', "exclude": ['
        local first_e=1 e
        IFS='|' read -ra parts <<<"$excl"
        for e in "${parts[@]}"; do
          if ((first_e)); then first_e=0; else printf ', '; fi
          printf '%s' "$(hermes_vm__json_str "$e")"
        done
        printf ']'
      fi
      printf ' }'
    done
    printf '\n  ],\n'
    printf '  "forwarded_ports": [\n'
    first=1
    for ((i = 0; i < ${#hermes_vm_cfg_ports_host[@]}; i++)); do
      if ((first)); then first=0; else printf ',\n'; fi
      local h="${hermes_vm_cfg_ports_host[$i]}"
      if [[ -z "$h" ]]; then
        printf '    { "host": null, "guest": %s, "protocol": %s }' \
          "$(hermes_vm__json_int "${hermes_vm_cfg_ports_guest[$i]}")" \
          "$(hermes_vm__json_str "${hermes_vm_cfg_ports_proto[$i]:-tcp}")"
      else
        printf '    { "host": %s, "guest": %s, "protocol": %s }' \
          "$(hermes_vm__json_int "$h")" \
          "$(hermes_vm__json_int "${hermes_vm_cfg_ports_guest[$i]}")" \
          "$(hermes_vm__json_str "${hermes_vm_cfg_ports_proto[$i]:-tcp}")"
      fi
    done
    printf '\n  ]\n'
    printf '}\n'
  } >"$cfg_json"

  # Static Vagrantfile. Provider-agnostic: reads config.json and dispatches
  # based on cfg['provider']. The vagrantfile_extra block is appended last
  # for power-user overrides.
  cat >"$vf_path" <<'RUBY'
# GENERATED by hermes-box-vm — do not edit by hand.
# Regenerate by running `hermes-box-vm up` (or any subcommand).

require 'json'
cfg = JSON.parse(File.read(File.join(__dir__, 'config.json')))

Vagrant.configure('2') do |config|
  config.vm.box = cfg['box']
  if cfg['box_version'] && !cfg['box_version'].to_s.empty?
    config.vm.box_version = cfg['box_version']
  end
  config.vm.box_check_update = cfg.fetch('box_check_update', true)
  config.vm.hostname = cfg['hostname']
  config.vm.define cfg['name']

  # The default /vagrant synced folder would rsync this state dir (cidata.iso,
  # config.json, .vagrant/) into the guest on every boot. Disable it; real
  # folders come from cfg['synced_folders'] below.
  config.vm.synced_folder '.', '/vagrant', disabled: true

  # Synced folders: type defaults to provider default when empty.
  Array(cfg['synced_folders']).each do |sf|
    host = sf['from']
    guest = sf['to']
    if guest.nil? || guest.to_s.empty?
      guest = File.join('/home', cfg.fetch('ssh_user', 'ubuntu'), File.basename(host))
    end
    kwargs = {}
    kwargs[:type] = sf['type'] unless sf['type'].nil? || sf['type'].to_s.empty?
    excludes = sf['exclude'] || []
    unless excludes.empty?
      kwargs[:rsync__exclude] = excludes
    end
    config.vm.synced_folder host, guest, **kwargs
  end

  # Forward host env vars into the VM.
  Array(cfg['env']).each do |name|
    if ENV[name.to_s] && !ENV[name.to_s].to_s.empty?
      config.env.enable name.to_s => ENV[name.to_s]
    end
  end

  cfg_provider = cfg.fetch('provider', 'virtualbox')
  config.vm.provider cfg_provider do |p|
    case cfg_provider
    when 'virtualbox'
      p.cpus = cfg.fetch('cpus', 2)
      p.memory = cfg.fetch('memory', 4096)
      disk = cfg['disk_size']
      if disk && !disk.to_s.empty? && disk.to_i > 0
        disk_file = File.join(File.dirname(__FILE__), "#{cfg.fetch('name','hermes-dev')}-disk2.vdi")
        # The attached second disk needs a SATA controller to live on. The
        # base box is often imported with only IDE/SCSI controllers, so
        # create one explicitly before attaching. Use a fixed 'SATA' name so
        # the storageattach below can target it.
        p.customize ['storagectl', :id, '--name', 'SATA', '--add', 'sata',
                     '--controller', 'IntelAhci', '--portcount', 4]
        unless File.exist?(disk_file)
          p.customize ['createhd', '--filename', disk_file, '--size', disk.to_i]
        end
        p.customize ['storageattach', :id,
                     '--storagectl', 'SATA',
                     '--port', 1, '--device', 0, '--type', 'hdd',
                     '--medium', disk_file]
      end
    when 'libvirt'
      p.cpus = cfg.fetch('cpus', 2)
      p.memory = cfg.fetch('memory', 4096)
      # Attach the NoCloud cloud-init seed ISO (built by hermes-vm__gen_cidata
      # into the state dir) so first boot completes in ~1 minute instead of
      # cloud-init hunting for a datasource for ~40 minutes. This is a plain
      # file in the state dir — no host admin required.
      cidata = File.join(__dir__, 'cidata.iso')
      if File.exist?(cidata)
        p.storage :file, :device => :cdrom, :path => cidata
      end
      disk = cfg['disk_size']
      if disk && !disk.to_s.empty? && disk.to_i > 0
        p.disk :size => "#{disk}M", :name => "#{cfg.fetch('name','hermes-dev')}-disk2"
      end
    end
  end

  # Forwarded ports. host == nil means "host_port = guest_port".
  Array(cfg['forwarded_ports']).each do |fp|
    host = fp['host']
    guest = fp['guest']
    proto = (fp['protocol'] || 'tcp').to_s
    host = guest if host.nil?
    config.vm.network 'forwarded_port',
                      guest: guest.to_i, host: host.to_i,
                      protocol: proto,
                      auto_correct: true
  end

  # SSH.
  config.ssh.username = cfg.fetch('ssh_user', 'ubuntu')
  if cfg['ssh_password'] && !cfg['ssh_password'].to_s.empty?
    config.ssh.password = cfg['ssh_password']
    config.ssh.insert_key = false
  end
  if cfg['ssh_key'] && !cfg['ssh_key'].to_s.empty?
    config.ssh.private_key_path = cfg['ssh_key']
  end

  # Provisioner.
  if cfg['shell_provisioner'] && !cfg['shell_provisioner'].to_s.strip.empty?
    config.vm.provision 'shell', inline: cfg['shell_provisioner']
  end
RUBY

  if [[ -n "$vagrantfile_extra" ]]; then
    printf '\n%s\n' "$vagrantfile_extra" >>"$vf_path"
  fi
  printf 'end\n' >>"$vf_path"
}

hermes_vm__resolve() {
  # Apply precedence: per-call flag (hermes_vm_cli_*) > YAML > defaults.
  # Populates hermes_vm_resolved_* used by __generate and the subcommands.
  hermes_vm_resolved_provider="${hermes_vm_cli_provider:-${hermes_vm_cfg_provider:-$hermes_vm_default_provider}}"
  hermes_vm_resolved_box="${hermes_vm_cli_box:-${hermes_vm_cfg_box:-$hermes_vm_default_box}}"
  hermes_vm_resolved_box_version="${hermes_vm_cli_box_version:-${hermes_vm_cfg_box_version:-}}"
  hermes_vm_resolved_box_check_update="${hermes_vm_cli_box_check_update:-${hermes_vm_cfg_box_check_update:-$hermes_vm_default_box_check_update}}"
  hermes_vm_resolved_hostname="${hermes_vm_cli_hostname:-${hermes_vm_cfg_hostname:-$hermes_vm_default_hostname}}"
  hermes_vm_resolved_name="${hermes_vm_cli_name:-${hermes_vm_cfg_name:-$hermes_vm_default_name}}"
  hermes_vm_resolved_cpus="${hermes_vm_cli_cpus:-${hermes_vm_cfg_cpus:-$hermes_vm_default_cpus}}"
  hermes_vm_resolved_memory="${hermes_vm_cli_memory:-${hermes_vm_cfg_memory:-$hermes_vm_default_memory}}"
  hermes_vm_resolved_disk_size="${hermes_vm_cli_disk_size:-${hermes_vm_cfg_disk_size:-$hermes_vm_default_disk_size}}"
  hermes_vm_resolved_ssh_user="${hermes_vm_cli_ssh_user:-${hermes_vm_cfg_ssh_user:-$hermes_vm_default_ssh_user}}"
  hermes_vm_resolved_ssh_password="${hermes_vm_cfg_ssh_password:-}"
  hermes_vm_resolved_shell_provisioner="${hermes_vm_cfg_shell_provisioner:-}"
  hermes_vm_resolved_vagrantfile_extra="${hermes_vm_cfg_vagrantfile_extra:-}"
  hermes_vm_resolved_ssh_key="${hermes_vm_cli_ssh_key:-}"
}

hermes_vm__ssh_user_effective() {
  printf '%s' "${hermes_vm_cli_ssh_user:-${hermes_vm_cfg_ssh_user:-$hermes_vm_default_ssh_user}}"
}

hermes_vm__ensure_state() {
  # Resolve config, write Vagrantfile + config.json. Returns non-zero on any
  # failure with a clear error.
  hermes_vm_state_dir="$(realpath -m "$hermes_vm_state_dir")"
  mkdir -p "$hermes_vm_state_dir"

  if [[ ! -r "$hermes_vm_config_file" ]]; then
    echo "[hermes-box-vm] config file not found: $hermes_vm_config_file" >&2
    return 1
  fi
  hermes_vm__load_config "$hermes_vm_config_file" || return 1
  hermes_vm__resolve

  # Build the cloud-init NoCloud seed ISO (fast first boot, no host admin).
  hermes_vm__gen_cidata \
    "$hermes_vm_state_dir" \
    "$hermes_vm_resolved_hostname" \
    "$(hermes_vm__ssh_user_effective)" || return 1

  hermes_vm__generate \
    "$hermes_vm_state_dir/config.json" "$hermes_vm_state_dir/Vagrantfile" \
    "$hermes_vm_resolved_provider" \
    "$hermes_vm_resolved_box" \
    "$hermes_vm_resolved_box_version" \
    "$hermes_vm_resolved_box_check_update" \
    "$hermes_vm_resolved_hostname" \
    "$hermes_vm_resolved_name" \
    "$hermes_vm_resolved_cpus" \
    "$hermes_vm_resolved_memory" \
    "$hermes_vm_resolved_disk_size" \
    "$hermes_vm_resolved_ssh_user" \
    "$hermes_vm_resolved_ssh_password" \
    "$hermes_vm_resolved_shell_provisioner" \
    "$hermes_vm_resolved_vagrantfile_extra" \
    "$hermes_vm_resolved_ssh_key"
}

hermes_vm__gen_cidata() {
  # Generate a NoCloud cloud-init seed (config drive) as a small ISO9660 in
  # the VM state dir. The ubuntu/jammy64-style cloud boxes run cloud-init on
  # first boot; with no datasource it hunts for one for ~40 minutes before
  # falling back to DHCP (every destroy+up looks stuck that long). The seed
  # gives cloud-init an instant NoCloud datasource: network comes up fast,
  # boot completes in ~a minute, and the vagrant user is re-created with
  # passwordless sudo. Pure files in $state_dir — no host admin needed.
  #
  # The ISO gets attached as a CD-ROM by the generated Vagrantfile (see
  # hermes_vm__generate). user-data below mirrors what the HashiCorp box
  # bakes in (vagrant user + insecure key), so SSH works with the regular
  # ~/.vagrant.d/insecure_private_key, and it adds the hostname + password.
  local state_dir="$1"
  local hostname_val="$2"
  local ssh_user_val="$3"
  local iso="$state_dir/cidata.iso"
  local seed_dir="$state_dir/cloud-init"
  [[ -f "$iso" ]] && return 0 # idempotent; wipe state dir to regenerate

  mkdir -p "$seed_dir"

  cat >"$seed_dir/user-data" <<EOF
#cloud-config
hostname: ${hostname_val}
manage_etc_hosts: true
users:
  - name: ${ssh_user_val}
    sudo: ALL=(ALL) NOPASSWD:ALL
    groups: sudo,adm
    shell: /bin/bash
    lock_passwd: false
    plain_text_passwd: ${ssh_user_val}
ssh_pwauth: true
disable_root: false
chpasswd:
  expire: false
EOF

  cat >"$seed_dir/meta-data" <<EOF
instance-id: ${hostname_val}
local-hostname: ${hostname_val}
EOF

  # build the ISO. pycdlib is pulled in ephemerally like PyYAML above; the
  # ISO9660 names must be D1-safe (A-Z, 0-9, underscore), cloud-init finds
  # the volume by label CIDATA. network-config is intentionally omitted:
  # cloud-init's fallback enables DHCP on the first NIC.
  local runner
  if command -v uv >/dev/null 2>&1; then
    runner=(uv run --with pycdlib python3)
  else
    echo "[hermes-box-vm] need 'uv' (preferred) to build the cloud-init seed ISO" >&2
    return 1
  fi

  "${runner[@]}" - "$iso" "$seed_dir" <<'PYEOF'
import os, sys
import pycdlib

iso_path, seed_dir = sys.argv[1], sys.argv[2]
iso = pycdlib.PyCdlib()
iso.new(interchange_level=3, joliet=3, rock_ridge="1.09", vol_ident="CIDATA")
fps = []
for name in ("user-data", "meta-data"):
    src = os.path.join(seed_dir, name)
    f = open(src, "rb")
    fps.append(f)
    iso.add_fp(f, os.path.getsize(src), "/%s.;1" % name.upper().replace("-", ""),
               rr_name=name, joliet_path="/%s" % name)
iso.write(iso_path)
iso.close()
for f in fps:
    f.close()
PYEOF
  if [[ ! -f "$iso" ]]; then
    echo "[hermes-box-vm] failed to build cloud-init seed ISO at $iso" >&2
    return 1
  fi
  echo "[hermes-box-vm] wrote cloud-init seed ISO $iso" >&2
  return 0
}

hermes_vm__run() {
  # Run `vagrant` with the given args inside the VM state dir.
  local debug="$1"; shift
  local cwd="$1"; shift
  local -a args=("$@")

  if [[ "$debug" == "1" ]]; then
    printf '[hermes-box-vm] cd %q && vagrant' "$cwd" >&2
    printf ' %q' "${args[@]}" >&2
    printf '\n' >&2
  fi
  ( cd "$cwd" && vagrant "${args[@]}" )
}

# ---------------------------------------------------------------------------
# YAML mutation helpers (used by `share` and `forward`). They rewrite the
# config file in place by inserting a new list item at the end of the
# targeted list, with an inline `# added by 'hermes-box-vm <sub>' on DATE`
# comment marker so the entry is easy to spot / grep-remove later.
# ---------------------------------------------------------------------------

hermes_vm__append_synced_folder() {
  local file="$1" host="$2" guest="$3" type="$4"
  local date; date="$(date +%Y-%m-%d)"
  local marker="# added by 'hermes-box-vm share' on $date"

  host="$(realpath -m "$host")"
  if [[ -z "$guest" ]]; then
    guest="/home/$(hermes_vm__ssh_user_effective)/$(basename "$host")"
  fi

  # Idempotency: if the same `from` is already in the YAML, no-op.
  local -a existing=()
  local json existing_str=""
  if json="$(hermes_vm__parse_yml "$file")" && [[ "$json" != "null" ]]; then
    if existing_str="$(HOME_VAL="$HOME" python3 -c '
import json, sys
vm = json.loads(sys.stdin.read()).get("vm") or {}
for sf in vm.get("synced_folders") or []:
    if isinstance(sf, dict):
        print(sf.get("from", ""))
    else:
        print(sf)
' <<<"$json")"; then
      if [[ -n "$existing_str" ]]; then
        mapfile -t existing <<<"$existing_str"
      fi
    fi
  fi
  local e host_norm
  host_norm="$(realpath -m "$host" 2>/dev/null || echo "$host")"
  for e in "${existing[@]}"; do
    [[ -n "$e" ]] || continue
    local en; en="$(realpath -m "$e" 2>/dev/null || echo "$e")"
    if [[ "$en" == "$host_norm" ]]; then
      echo "[hermes-box-vm] synced folder '$host_norm' already present in $file; nothing to do" >&2
      return 0
    fi
  done

  # Insert before the next sibling key (indent 2) of the synced_folders:
  # block, or at end-of-file if there is no sibling.
  local tmp; tmp="$(mktemp)"
  local in_block=0 inserted=0 line
  while IFS= read -r line || [[ -n "$line" ]]; do
    if ((in_block == 0)) && [[ "$line" =~ ^[[:space:]]*synced_folders:[[:space:]]*$ ]]; then
      printf '%s\n' "$line" >>"$tmp"
      in_block=1
      continue
    fi
    if ((in_block == 1)); then
      # Sibling key at indent 2 ends the list block.
      if [[ "$line" =~ ^[[:space:]]{2}[A-Za-z_] ]]; then
        if [[ -n "$type" ]]; then
          printf '    - from: %s\n      to: %s\n      type: %s  %s\n' \
            "$host_norm" "$guest" "$type" "$marker" >>"$tmp"
        else
          printf '    - from: %s\n      to: %s  %s\n' \
            "$host_norm" "$guest" "$marker" >>"$tmp"
        fi
        inserted=1
        in_block=0
        printf '%s\n' "$line" >>"$tmp"
        continue
      fi
      printf '%s\n' "$line" >>"$tmp"
      continue
    fi
    printf '%s\n' "$line" >>"$tmp"
  done <"$file"

  if ((!inserted)); then
    if ! grep -q '^vm:' "$file"; then
      printf '\nvm:\n  synced_folders:\n' >>"$tmp"
    elif ((in_block == 1)); then
      printf '\n' >>"$tmp"
    fi
    if [[ -n "$type" ]]; then
      printf '    - from: %s\n      to: %s\n      type: %s  %s\n' \
        "$host_norm" "$guest" "$type" "$marker" >>"$tmp"
    else
      printf '    - from: %s\n      to: %s  %s\n' \
        "$host_norm" "$guest" "$marker" >>"$tmp"
    fi
  fi

  mv "$tmp" "$file"
  echo "[hermes-box-vm] appended synced folder '$host_norm' → '$guest' to $file" >&2
}

hermes_vm__append_forwarded_port() {
  local file="$1" host="$2" guest="$3" proto="$4"
  local date; date="$(date +%Y-%m-%d)"
  local marker="# added by 'hermes-box-vm forward' on $date"
  proto="${proto:-tcp}"

  # Idempotency on (host|guest) + proto. host may be empty (= guest-only).
  local -a existing_keys=()
  local json existing_keys_str=""
  if json="$(hermes_vm__parse_yml "$file")" && [[ "$json" != "null" ]]; then
    if existing_keys_str="$(HOME_VAL="$HOME" python3 -c '
import json, sys
vm = json.loads(sys.stdin.read()).get("vm") or {}
for fp in vm.get("forwarded_ports") or []:
    if isinstance(fp, dict):
        print("%s|%s|%s" % (fp.get("host"), fp.get("guest"), fp.get("protocol", "tcp")))
    else:
        print("|%s|tcp" % fp)
' <<<"$json")"; then
      if [[ -n "$existing_keys_str" ]]; then
        mapfile -t existing_keys <<<"$existing_keys_str"
      fi
    fi
  fi
  local key="$host|$guest|$proto" key_alt="|$guest|$proto"
  local ek
  for ek in "${existing_keys[@]}"; do
    if [[ "$ek" == "$key" || "$ek" == "$key_alt" ]]; then
      echo "[hermes-box-vm] forwarded port $host:$guest/$proto already present in $file; nothing to do" >&2
      return 0
    fi
  done

  local tmp; tmp="$(mktemp)"
  local in_block=0 inserted=0 line
  while IFS= read -r line || [[ -n "$line" ]]; do
    if ((in_block == 0)) && [[ "$line" =~ ^[[:space:]]*forwarded_ports:[[:space:]]*$ ]]; then
      printf '%s\n' "$line" >>"$tmp"
      in_block=1
      continue
    fi
    if ((in_block == 1)); then
      if [[ "$line" =~ ^[[:space:]]{2}[A-Za-z_] ]]; then
        if [[ -n "$host" ]]; then
          printf '    - host: %s\n      guest: %s\n      protocol: %s  %s\n' \
            "$host" "$guest" "$proto" "$marker" >>"$tmp"
        else
          printf '    - %s  %s\n' "$guest" "$marker" >>"$tmp"
        fi
        inserted=1
        in_block=0
        printf '%s\n' "$line" >>"$tmp"
        continue
      fi
      printf '%s\n' "$line" >>"$tmp"
      continue
    fi
    printf '%s\n' "$line" >>"$tmp"
  done <"$file"

  if ((!inserted)); then
    if ! grep -q '^vm:' "$file"; then
      printf '\nvm:\n  forwarded_ports:\n' >>"$tmp"
    elif ((in_block == 1)); then
      printf '\n' >>"$tmp"
    fi
    if [[ -n "$host" ]]; then
      printf '    - host: %s\n      guest: %s\n      protocol: %s  %s\n' \
        "$host" "$guest" "$proto" "$marker" >>"$tmp"
    else
      printf '    - %s  %s\n' "$guest" "$marker" >>"$tmp"
    fi
  fi

  mv "$tmp" "$file"
  echo "[hermes-box-vm] appended forwarded port $host:$guest/$proto to $file" >&2
}

# ---------------------------------------------------------------------------
# Main entry point
# ---------------------------------------------------------------------------

hermes-box-vm() {
  # -----------------------------------------------------------------------
  # Resolve paths at call time so changes to HERMES_CONFIG /
  # HERMES_STATE_DIR / HERMES_VM_STATE_DIR after sourcing are picked up.
  # -----------------------------------------------------------------------
  hermes_vm_state_dir="${HERMES_VM_STATE_DIR:-${HERMES_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/hermes}/vm}"

  # Config file selection (same pre-scan pattern as hermes-box: walk argv
  # once to pick up -c/--config before doing anything else).
  local config_file="${HERMES_CONFIG:-${DOTFILES:-$HOME/.hermes}/ai/hermes/hermes-box.yml}"
  local config_given=0
  local -a scan=("$@")
  local i
  for ((i = 0; i < ${#scan[@]}; i++)); do
    case "${scan[i]}" in
      --) break ;;
      -c | --config)
        if ((i + 1 < ${#scan[@]})); then
          config_file="${scan[i + 1]}"
          config_given=1
          ((i++))
        fi
        ;;
      -*) : ;;
      *) break ;;
    esac
  done
  if ((config_given)) && [[ ! -e "$config_file" ]]; then
    echo "[hermes-box-vm] config file not found: $config_file" >&2
    return 1
  fi
  hermes_vm_config_file="$config_file"

  # -----------------------------------------------------------------------
  # Reset per-call override vars + scratch.
  # -----------------------------------------------------------------------
  hermes_vm_cli_provider=""
  hermes_vm_cli_box=""
  hermes_vm_cli_box_version=""
  hermes_vm_cli_box_check_update=""
  hermes_vm_cli_hostname=""
  hermes_vm_cli_name=""
  hermes_vm_cli_cpus=""
  hermes_vm_cli_memory=""
  hermes_vm_cli_disk_size=""
  hermes_vm_cli_ssh_user=""
  hermes_vm_cli_ssh_key=""
  local debug=0
  local -a extra_ports=()   # "HOST:GUEST:PROTO"
  local -a cmd=()

  # Pull the subcommand (first positional arg) before flag parsing. The value
  # after -c/--config is an option argument, not the subcommand.
  local subcmd="" skip_next=0
  for arg in "$@"; do
    if ((skip_next)); then skip_next=0; continue; fi
    case "$arg" in
      -c | --config) skip_next=1 ;;
      -*) : ;;
      *) subcmd="$arg"; break ;;
    esac
  done

  if [[ "$subcmd" == "help" || "$subcmd" == "-h" || "$subcmd" == "--help" ]]; then
    hermes_vm__usage
    return 0
  fi

  # -----------------------------------------------------------------------
  # Flag parsing.
  # -----------------------------------------------------------------------
  local arg=""
  while (($# > 0)); do
    arg="$1"
    shift
    case "$arg" in
      --) cmd+=("$@"); break ;;
      -c | --config)
        if (($# == 0)); then echo "[hermes-box-vm] $arg needs a FILE" >&2; return 1; fi
        shift ;; # already handled
      -p | --ports)
        if (($# == 0)); then echo "[hermes-box-vm] $arg needs HOST:GUEST[,...]" >&2; return 1; fi
        local parts=()
        IFS=',' read -ra parts <<<"$1"
        local part
        for part in "${parts[@]}"; do
          if [[ "$part" =~ ^([0-9]+):([0-9]+)(/(tcp|udp))?$ ]]; then
            extra_ports+=("${BASH_REMATCH[1]}:${BASH_REMATCH[2]}:${BASH_REMATCH[4]:-tcp}")
          else
            echo "[hermes-box-vm] bad port spec '$part' (want HOST:GUEST or HOST:GUEST/tcp|udp)" >&2
            return 1
          fi
        done
        shift
        ;;
      --provider)
        if (($# == 0)); then echo "[hermes-box-vm] $arg needs a provider" >&2; return 1; fi
        hermes_vm_cli_provider="$1"; shift
        ;;
      --box)
        if (($# == 0)); then echo "[hermes-box-vm] $arg needs a box" >&2; return 1; fi
        hermes_vm_cli_box="$1"; shift
        ;;
      --box-version)
        if (($# == 0)); then echo "[hermes-box-vm] $arg needs a version" >&2; return 1; fi
        hermes_vm_cli_box_version="$1"; shift
        ;;
      --cpus)
        if (($# == 0)); then echo "[hermes-box-vm] $arg needs a count" >&2; return 1; fi
        hermes_vm_cli_cpus="$1"; shift
        ;;
      --memory)
        if (($# == 0)); then echo "[hermes-box-vm] $arg needs MB" >&2; return 1; fi
        hermes_vm_cli_memory="$1"; shift
        ;;
      --disk-size)
        if (($# == 0)); then echo "[hermes-box-vm] $arg needs MB" >&2; return 1; fi
        hermes_vm_cli_disk_size="$1"; shift
        ;;
      --ssh-user)
        if (($# == 0)); then echo "[hermes-box-vm] $arg needs a user" >&2; return 1; fi
        hermes_vm_cli_ssh_user="$1"; shift
        ;;
      --ssh-key)
        if (($# == 0)); then echo "[hermes-box-vm] $arg needs a PATH" >&2; return 1; fi
        hermes_vm_cli_ssh_key="$1"; shift
        ;;
      --debug) debug=1 ;;
      -h | --help)
        hermes_vm__usage
        return 0
        ;;
      -*) echo "[hermes-box-vm] unknown option: $arg" >&2; return 1 ;;
      *)  cmd+=("$arg") ;;
    esac
  done

  # -----------------------------------------------------------------------
  # Subcommand dispatch.
  # -----------------------------------------------------------------------
  case "$subcmd" in
    "")
      echo "[hermes-box-vm] missing subcommand. Run 'hermes-box-vm help'." >&2
      return 1
      ;;

    config)
      echo "${hermes_vm_config_file}"
      return 0
      ;;

    info)
      hermes_vm__ensure_state || return 1
      cat "$hermes_vm_state_dir/config.json"
      return 0
      ;;

    share)
      if ((${#cmd[@]} < 2)); then
        echo "[hermes-box-vm] share needs PATH[:GUEST[:type]]" >&2
        return 1
      fi
      local spec="${cmd[1]}"
      local host="${spec%%:*}"
      local rest="${spec#*:}"
      local guest=""
      local type=""
      if [[ "$rest" != "$spec" ]]; then
        # The last segment is a known type only if it matches exactly.
        if [[ "$rest" =~ ^(.+):(nfs|rsync|virtualbox|smb|9p)$ ]]; then
          guest="${BASH_REMATCH[1]}"
          type="${BASH_REMATCH[2]}"
        else
          guest="$rest"
        fi
      fi
      hermes_vm__append_synced_folder "$hermes_vm_config_file" "$host" "$guest" "$type"
      return $?
      ;;

    forward)
      if ((${#extra_ports[@]} == 0)); then
        echo "[hermes-box-vm] forward needs -p HOST:GUEST[,...]" >&2
        return 1
      fi
      local p hp gp pr rc=0
      for p in "${extra_ports[@]}"; do
        IFS=':' read -r hp gp pr <<<"$p"
        hermes_vm__append_forwarded_port "$hermes_vm_config_file" "$hp" "$gp" "$pr" || rc=$?
      done
      return "$rc"
      ;;

    up)
      if ! hermes_vm__need; then return 1; fi
      hermes_vm__ensure_state || return 1
      # Append -p-derived ports as runtime forwards (don't touch YAML).
      if ((${#extra_ports[@]} > 0)); then
        local p hp gp pr
        for p in "${extra_ports[@]}"; do
          IFS=':' read -r hp gp pr <<<"$p"
          [[ -z "$hp" ]] && hp="$gp"
          hermes_vm_cfg_ports_host+=("$hp")
          hermes_vm_cfg_ports_guest+=("$gp")
          hermes_vm_cfg_ports_proto+=("${pr:-tcp}")
        done
        hermes_vm__resolve
        hermes_vm__generate \
          "$hermes_vm_state_dir/config.json" "$hermes_vm_state_dir/Vagrantfile" \
          "$hermes_vm_resolved_provider" \
          "$hermes_vm_resolved_box" \
          "$hermes_vm_resolved_box_version" \
          "$hermes_vm_resolved_box_check_update" \
          "$hermes_vm_resolved_hostname" \
          "$hermes_vm_resolved_name" \
          "$hermes_vm_resolved_cpus" \
          "$hermes_vm_resolved_memory" \
          "$hermes_vm_resolved_disk_size" \
          "$hermes_vm_resolved_ssh_user" \
          "$hermes_vm_resolved_ssh_password" \
          "$hermes_vm_resolved_shell_provisioner" \
          "$hermes_vm_resolved_vagrantfile_extra" \
          "$hermes_vm_resolved_ssh_key"
      fi
      local -a passthrough=()
      for ((i = 1; i < ${#cmd[@]}; i++)); do passthrough+=("${cmd[i]}"); done
      hermes_vm__run "$debug" "$hermes_vm_state_dir" up "${passthrough[@]}"
      return $?
      ;;

    down|halt|destroy|status)
      if ! hermes_vm__need; then return 1; fi
      mkdir -p "$hermes_vm_state_dir"
      hermes_vm__run "$debug" "$hermes_vm_state_dir" "${cmd[0]}" "${cmd[@]:1}"
      return $?
      ;;

    ssh)
      if ! hermes_vm__need; then return 1; fi
      hermes_vm__ensure_state || return 1
      if ((${#cmd[@]} > 1)); then
        # Anything after `ssh` is forwarded as the command to run.
        local -a ssh_args=(-c "${cmd[*]:1}")
        hermes_vm__run "$debug" "$hermes_vm_state_dir" ssh "${ssh_args[@]}"
      else
        hermes_vm__run "$debug" "$hermes_vm_state_dir" ssh
      fi
      return $?
      ;;

    exec)
      if ! hermes_vm__need; then return 1; fi
      hermes_vm__ensure_state || return 1
      if ((${#cmd[@]} < 2)); then
        echo "[hermes-box-vm] exec needs a COMMAND" >&2
        return 1
      fi
      local joined="${cmd[*]:1}"
      hermes_vm__run "$debug" "$hermes_vm_state_dir" ssh -c "$joined"
      return $?
      ;;

    ssh-config)
      if ! hermes_vm__need; then return 1; fi
      hermes_vm__ensure_state || return 1
      hermes_vm__run "$debug" "$hermes_vm_state_dir" ssh-config
      return $?
      ;;

    provision|reload)
      if ! hermes_vm__need; then return 1; fi
      hermes_vm__ensure_state || return 1
      local -a passthrough=()
      for ((i = 1; i < ${#cmd[@]}; i++)); do passthrough+=("${cmd[i]}"); done
      hermes_vm__run "$debug" "$hermes_vm_state_dir" "${cmd[0]}" "${passthrough[@]}"
      return $?
      ;;

    reboot)
      if ! hermes_vm__need; then return 1; fi
      hermes_vm__ensure_state || return 1
      hermes_vm__run "$debug" "$hermes_vm_state_dir" ssh -c "sudo reboot" || true
      return 0
      ;;

    snapshot|vagrant)
      if ! hermes_vm__need; then return 1; fi
      mkdir -p "$hermes_vm_state_dir"
      hermes_vm__run "$debug" "$hermes_vm_state_dir" "${cmd[0]}" "${cmd[@]:1}"
      return $?
      ;;

    *)
      echo "[hermes-box-vm] unknown subcommand: $subcmd" >&2
      echo "[hermes-box-vm] run 'hermes-box-vm help' for the list" >&2
      return 1
      ;;
  esac
}

# Short alias.
hb-vm() { hermes-box-vm "$@"; }
