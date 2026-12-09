#!/usr/bin/env bash

###############################################################################
# hermes-box
#
# Run Nous Research's Hermes Agent inside a podman container so it stays
# filesystem-isolated from the host. By default the container can only see:
#
#   - its own state folder (config, sessions, memory, auth) at /opt/data
#   - the knowledge folder, mounted at /opt/data/skills and /opt/data/cron
#   - project directories from the config's `projects:` list, mounted
#     read-write under /projects
#   - the folders you explicitly grant it with --rw / --ro
#
# Everything else on the host is invisible to the agent, so its "diagnostic"
# shell commands run against the container root filesystem, not your system.
# This is the containment tradeoff: if the agent needs your real files, mount
# them in with --rw or --ro.
#
# Two persistent folders, split by what survives a machine swap:
#
#   knowledge dir  (default: /personal-files/documents/obsidian-notes/
#     hermes-personal — set via ${HERMES_KNOWLEDGE_DIR} in hermes-box.yml, -k
#     to override)
#     The agent's portable brain: skills/, cron/, knowledge/, memories/,
#     hooks/ and plans/ subfolders (configurable via knowledge_subdirs). Each
#     is bind-mounted read-write over the matching HERMES_HOME subdir, so
#     Hermes autoloads and manages them as its native dirs. When it learns
#     something new it writes a skill into knowledge/skills. Single files
#     (SOUL.md, via knowledge_files) are mounted at their HERMES_HOME path
#     the same way. Clone it on every machine. On first boot the bundled
#     skills from the image are synced in here too.
#
#   state dir  (default: ${HERMES_STATE_DIR:-~/.local/state}/hermes, -s to
#     override)
#     Machine-local state: config.yaml, auth, sessions, memories, logs, ...
#     mounted at /opt/data (the HERMES_HOME root). NOT git-tracked, but a
#     plain host folder, so it is easy to back up (rclone, tar, borg...).
#     `hermes-box --state DIR` lets you keep several profiles around.
#
# Configuration lives in $DOTFILES/ai/hermes/hermes-box.yml (-c FILE or
# $HERMES_CONFIG to pick another): image, name, state/knowledge dirs,
# knowledge subdirs, projects, workdir, network, rw/ro mounts and env vars.
# Precedence:
# CLI flags > HERMES_* env vars (HERMES_CONFIG, HERMES_IMAGE, HERMES_STATE_DIR,
# HERMES_KNOWLEDGE_DIR; HERMES_BOX_* aliases) > the config file > built-in
# defaults. Values may use ${VAR} / ${VAR:-default} expansion and ~ for $HOME.
#
# Layered containment:
#   1. podman bind mounts are ro or rw as you decide per folder.
#   2. HERMES_WRITE_SAFE_ROOT is set to the rw folders (plus /opt/data), so
#      the agent's write_file/patch tools refuse paths outside those roots.
#   3. Default network is the isolated rootless NAT, not --network host.
#   4. Rootless podman runs with --userns=keep-id:uid=10000,gid=10000: the
#      image's built-in hermes user (uid 10000) maps directly to your host
#      uid, so files Hermes writes are owned by you — no subuid remapping,
#      and git works on mounted folders even while the container runs.
#      HERMES_UID/HERMES_GID are deliberately NOT passed (stage2-hook would
#      usermod hermes to that uid, which under keep-id lands in the subuid
#      range again and recreates the ownership bug). On rootful podman the
#      image's own HERMES_UID remap is used instead.
#
# Usage:
#   hermes-box [OPTIONS] [--] [CMD [ARG...]]
#
#   With no CMD the interactive Hermes TUI is started. Any CMD is passed
#   through to the image entrypoint (hermes subcommand passthrough).
#
# Options:
#   -c, --config FILE   hermes-box.yml to load (default: $DOTFILES/ai/hermes/
#                       hermes-box.yml, or $HERMES_CONFIG)
#   -w, --rw PATH       mount PATH read-write into the container (repeatable)
#                       also added to HERMES_WRITE_SAFE_ROOT
#   -r, --ro PATH       mount PATH read-only into the container (repeatable)
#   -k, --knowledge DIR knowledge folder (default: from hermes-box.yml, i.e.
#                       ${HERMES_KNOWLEDGE_DIR} → /personal-files/documents/
#                       obsidian-notes/hermes-personal); its skills/ and cron/
#                       subfolders are mounted rw into HERMES_HOME
#   -s, --state DIR     state folder (default: ${HERMES_STATE_DIR:-~/.local/
#                       state}/hermes); mounted at /opt/data as the
#                       HERMES_HOME root
#   -W, --workdir DIR   container working directory (default: /opt/data)
#   -n, --network MODE  podman network mode (default: isolated NAT)
#   -e, --env K=V       extra environment variable (repeatable)
#   -i, --image IMG     image reference (default: docker.io/nousresearch/
#                       hermes-agent:latest, or $HERMES_IMAGE)
#       --name NAME     container name (default: hermes-box)
#       --pull          force podman to refresh the image before running
#                       (passes --pull=always to podman run)
#       --keep          keep the container after exit (default is --rm)
#       --debug         print the podman command instead of running silently
#   -h, --help          show this help
#
# Examples:
#   hermes-box                                   # interactive TUI
#   hermes-box chat -q "summarize this repo"     # one-shot query
#   hermes-box --rw ~/projects/foo --ro ~/references -- chat
#   hermes-box --knowledge ~/git/hermes-knowledge   # custom knowledge folder
#   hermes-box --network host gateway run        # run the messaging gateway
#   hermes-box --pull                             # refresh the image, then start
#
# Migration note: older hermes-box versions kept everything in the named
# podman volume "hermes-box-state". If you have data in it and the new state
# folder is empty, hermes-box prints the exact cp command to move it over.
###############################################################################

# Default image reference. Overridable per call with --image or env.
hermes_box_image="docker.io/nousresearch/hermes-agent:latest"

# Built-in defaults. Precedence, highest first: CLI flags > HERMES_* env vars
# (HERMES_CONFIG, HERMES_IMAGE, HERMES_STATE_DIR, HERMES_KNOWLEDGE_DIR;
# HERMES_BOX_* kept as aliases) > hermes-box.yml (hermes_box__load_config) >
# these built-ins. State defaults to a machine-local host folder: easy to back
# up, never git-tracked. Knowledge lives in the Obsidian vault (git-tracked
# there, cloned across machines); hermes-box.yml usually points at it via
# ${HERMES_KNOWLEDGE_DIR}. The legacy named volume is kept around only to
# detect old data and print a one-time migration hint.
hermes_box_state_volume="hermes-box-state"
hermes_box_config_file="${DOTFILES:-$HOME/.hermes}/ai/hermes/hermes-box.yml"
hermes_box_state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/hermes"
hermes_box_knowledge_dir="/personal-files/documents/obsidian-notes/hermes-personal"

# Subdirs of the knowledge dir mounted read-write into HERMES_HOME, i.e. the
# parts of the agent's brain we want cloned across machines (the config file's
# knowledge_subdirs key overrides this).
hermes_box_knowledge_subdirs=(skills cron knowledge memories hooks plans)

# Single files of the knowledge dir mounted read-write at the matching
# HERMES_HOME path (config file's knowledge_files key overrides this). Unlike
# subdirs these must already exist; a missing file is skipped with a warning
# rather than created as a directory.
hermes_box_knowledge_files=(SOUL.md)

hermes_box__need() {
  # Preflight: podman installed and the image reachable (auto-pull when a
  # registry tag is given; bail with a clear error otherwise).
  if ! command -v podman >/dev/null 2>&1; then
    echo "[hermes-box] podman was not found on PATH" >&2
    return 1
  fi
  return 0
}

hermes_box__usage() {
  sed -n '2,/^# Default image reference/p' "$DOTFILES/bash/helpers/hermes.sh" |
    sed '/^# Default image reference/d' |
    sed 's/^# \{0,1\}//' |
    sed '/^$/d'
}

hermes_box__expand_val() {
  # Expand ${VAR} and ${VAR:-default} plus a leading ~. Defaults must not
  # contain nested braces — use ~ for $HOME (e.g. ${XDG_STATE_HOME:-~/.local/
  # state}). Unset vars expand to their default, or to empty.
  local v="$1"
  local m name def repl
  v="${v/#\~/$HOME}"
  while [[ "$v" =~ \$\{([A-Za-z_][A-Za-z0-9_]*)(:-([^}]*))?\} ]]; do
    m="${BASH_REMATCH[0]}"
    name="${BASH_REMATCH[1]}"
    def="${BASH_REMATCH[3]:-}"
    if [[ -n "${!name+x}" ]]; then
      repl="${!name//&/\\&}" # guard against & in the env value
    else
      repl="${def//&/\\&}"
    fi
    v="${v//"$m"/$repl}"
  done
  v="${v/#\~/$HOME}"
  printf '%s' "$v"
}

hermes_box__load_config() {
  # Minimal YAML-subset reader for hermes-box.yml: `key: value` scalars and
  # indented `- item` lists, `#` comments, quoted values, ${VAR} expansion.
  # Known keys map to hermes_box_cfg_*; anything else is an error so typos
  # do not silently fall back to defaults. A missing file is a no-op.
  local file="$1"
  hermes_box_cfg_image=""
  hermes_box_cfg_name=""
  hermes_box_cfg_state_dir=""
  hermes_box_cfg_knowledge_dir=""
  hermes_box_cfg_workdir=""
  hermes_box_cfg_network=""
  hermes_box_cfg_rw=()
  hermes_box_cfg_ro=()
  hermes_box_cfg_env=()
  hermes_box_cfg_subdirs=()
  hermes_box_cfg_files=()
  hermes_box_cfg_projects_src=()
  hermes_box_cfg_projects_tgt=()
  [[ -r "$file" ]] || return 0

  local line key val item item_raw current_key="" pending_from=""
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    if [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]]; then
      continue
    fi

    # Continuation of a `- from: PATH` project entry: the next line must be
    # `to: TARGET`. Anything else means the entry is malformed.
    if [[ -n "$pending_from" ]]; then
      if [[ "$line" =~ ^[[:space:]]*to:[[:space:]]*(.*)$ ]]; then
        hermes_box_cfg_projects_src+=("$pending_from")
        hermes_box_cfg_projects_tgt+=("$(hermes_box__expand_val "${BASH_REMATCH[1]}")")
        pending_from=""
        continue
      fi
      echo "[hermes-box] config: project entry needs a 'to:' line in $file: $line" >&2
      return 1
    fi

    if [[ "$line" =~ ^[[:space:]]*-\ (.*)$ ]]; then
      item_raw="${BASH_REMATCH[1]}" # save now: a failing =~ below unsets BASH_REMATCH
      item="$(hermes_box__expand_val "$item_raw")"
      if [[ "$current_key" == projects ]]; then
        if [[ "$item_raw" =~ ^to:[[:space:]]* ]]; then
          echo "[hermes-box] config: project item has 'to:' without 'from:' in $file" >&2
          return 1
        fi
        if [[ "$item_raw" =~ ^from:[[:space:]]*(.*)$ ]]; then
          pending_from="$(hermes_box__expand_val "${BASH_REMATCH[1]}")"
        else
          hermes_box_cfg_projects_src+=("$item")
          hermes_box_cfg_projects_tgt+=("")
        fi
        continue
      fi
      case "$current_key" in
        rw)                hermes_box_cfg_rw+=("$item") ;;
        ro)                hermes_box_cfg_ro+=("$item") ;;
        env)               hermes_box_cfg_env+=("$item") ;;
        knowledge_subdirs) hermes_box_cfg_subdirs+=("$item") ;;
        knowledge_files)   hermes_box_cfg_files+=("$item") ;;
        *)
          echo "[hermes-box] config: list item outside a known key in $file: $line" >&2
          return 1
          ;;
      esac
      continue
    fi

    if [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*):[[:space:]]*(.*)$ ]]; then
      key="${BASH_REMATCH[1]}"
      val="${BASH_REMATCH[2]}"
      current_key="$key"
      val="${val%% #*}"                     # strip trailing comment
      val="${val%"${val##*[![:space:]]}"}" # trim trailing whitespace
      if [[ "$val" =~ ^\"(.*)\"$ || "$val" =~ ^\'(.*)\'$ ]]; then
        val="${BASH_REMATCH[1]}"
      fi
      case "$key" in
        image)            hermes_box_cfg_image="$(hermes_box__expand_val "$val")" ;;
        name)             hermes_box_cfg_name="$(hermes_box__expand_val "$val")" ;;
        state_dir)        hermes_box_cfg_state_dir="$(hermes_box__expand_val "$val")" ;;
        knowledge_dir)    hermes_box_cfg_knowledge_dir="$(hermes_box__expand_val "$val")" ;;
        workdir)          hermes_box_cfg_workdir="$(hermes_box__expand_val "$val")" ;;
        network)          hermes_box_cfg_network="$(hermes_box__expand_val "$val")" ;;
        rw | ro | env | knowledge_subdirs | knowledge_files | projects) : ;; # list start; items follow below
        *)
          echo "[hermes-box] config: unknown key '$key' in $file" >&2
          return 1
          ;;
      esac
      continue
    fi

    echo "[hermes-box] config: cannot parse line in $file: $line" >&2
    return 1
  done < "$file"

  if [[ -n "$pending_from" ]]; then
    echo "[hermes-box] config: project entry is missing its 'to:' line in $file" >&2
    return 1
  fi
}

hermes-box() {
  # -------------------------------------------------------------------------
  # Config file. -c/--config (or $HERMES_BOX_CONFIG) selects it. A first pass
  # finds it wherever it appears in argv (stopping at the CMD passthrough) so
  # it loads before the per-option overrides below are applied.
  # -------------------------------------------------------------------------
  local config_file="${HERMES_CONFIG:-${HERMES_BOX_CONFIG:-$hermes_box_config_file}}"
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
      *) break ;; # first positional: the rest is the CMD passthrough
    esac
  done

  if ((config_given)) && [[ ! -e "$config_file" ]]; then
    echo "[hermes-box] config file not found: $config_file" >&2
    return 1
  fi
  hermes_box__load_config "$config_file" || return 1

  # -------------------------------------------------------------------------
  # Values, in precedence order: CLI flags (parsed below) > HERMES_BOX_* env
  # vars > hermes-box.yml > built-in defaults.
  # -------------------------------------------------------------------------
  local -a rw_mounts=("${hermes_box_cfg_rw[@]}")
  local -a ro_mounts=("${hermes_box_cfg_ro[@]}")
  local -a extra_env=("${hermes_box_cfg_env[@]}")
  local image="${hermes_box_cfg_image:-$hermes_box_image}"
  local name="${hermes_box_cfg_name:-hermes-box}"
  local state_dir="${hermes_box_cfg_state_dir:-$hermes_box_state_dir}"
  local state_explicit=0
  local knowledge_dir="${hermes_box_cfg_knowledge_dir:-$hermes_box_knowledge_dir}"
  local workdir="${hermes_box_cfg_workdir:-/opt/data}"
  local network_mode="${hermes_box_cfg_network:-}"
  local -a knowledge_subdirs=("${hermes_box_cfg_subdirs[@]}")
  if ((${#knowledge_subdirs[@]} == 0)); then
    knowledge_subdirs=("${hermes_box_knowledge_subdirs[@]}")
  fi
  local -a knowledge_files=("${hermes_box_cfg_files[@]}")
  if ((${#knowledge_files[@]} == 0)); then
    knowledge_files=("${hermes_box_knowledge_files[@]}")
  fi

  # Env overrides beat the config file (CLI flags still win below). Canonical
  # names are HERMES_*; HERMES_BOX_* are kept as aliases.
  if [[ -n "${HERMES_IMAGE:-}" ]]; then
    image="$HERMES_IMAGE"
  elif [[ -n "${HERMES_BOX_IMAGE:-}" ]]; then
    image="$HERMES_BOX_IMAGE"
  fi
  if [[ -n "${HERMES_STATE_DIR:-}" ]]; then
    state_dir="$HERMES_STATE_DIR"
    state_explicit=1
  elif [[ -n "${HERMES_BOX_STATE_DIR:-}" ]]; then
    state_dir="$HERMES_BOX_STATE_DIR"
    state_explicit=1
  fi
  if [[ -n "${HERMES_KNOWLEDGE_DIR:-}" ]]; then
    knowledge_dir="$HERMES_KNOWLEDGE_DIR"
  elif [[ -n "${HERMES_BOX_KNOWLEDGE:-}" ]]; then
    knowledge_dir="$HERMES_BOX_KNOWLEDGE"
  fi

  local keep=0
  local debug=0
  local pull=0
  local want_tty=0
  local -a cmd=()
  local arg=""

  if [[ -t 0 ]]; then
    want_tty=1
  fi

  while (($# > 0)); do
    arg="$1"
    shift

    case "$arg" in
      --)
        cmd+=("$@")
        break
        ;;
      -c | --config)
        if (($# == 0)); then echo "[hermes-box] $arg needs a FILE" >&2; return 1; fi
        shift
        ;; # already loaded during the pre-scan above
      -w | --rw)
        if (($# == 0)); then echo "[hermes-box] $arg needs a PATH" >&2; return 1; fi
        rw_mounts+=("$1")
        shift
        ;;
      -r | --ro)
        if (($# == 0)); then echo "[hermes-box] $arg needs a PATH" >&2; return 1; fi
        ro_mounts+=("$1")
        shift
        ;;
      -s | --state)
        if (($# == 0)); then echo "[hermes-box] $arg needs a DIR" >&2; return 1; fi
        state_dir="$1"
        state_explicit=1
        shift
        ;;
      -k | --knowledge)
        if (($# == 0)); then echo "[hermes-box] $arg needs a DIR" >&2; return 1; fi
        knowledge_dir="$1"
        shift
        ;;
      -W | --workdir)
        if (($# == 0)); then echo "[hermes-box] $arg needs a DIR" >&2; return 1; fi
        workdir="$1"
        shift
        ;;
      -n | --network)
        if (($# == 0)); then echo "[hermes-box] $arg needs a MODE" >&2; return 1; fi
        network_mode="$1"
        shift
        ;;
      -e | --env)
        if (($# == 0)); then echo "[hermes-box] $arg needs K=V" >&2; return 1; fi
        extra_env+=("$1")
        shift
        ;;
      -i | --image)
        if (($# == 0)); then echo "[hermes-box] $arg needs an IMAGE" >&2; return 1; fi
        image="$1"
        shift
        ;;
      --name)
        if (($# == 0)); then echo "[hermes-box] --name needs a NAME" >&2; return 1; fi
        name="$1"
        shift
        ;;
      --keep)
        keep=1
        ;;
      --pull)
        pull=1
        ;;
      --debug)
        debug=1
        ;;
      -h | --help)
        hermes_box__usage
        return 0
        ;;
      -*)
        echo "[hermes-box] unknown option: $arg" >&2
        hermes_box__usage >&2
        return 1
        ;;
      *)
        cmd=("$arg" "$@")
        break
        ;;
    esac
  done

  # -------------------------------------------------------------------------
  # Preflight: podman installed. The image is resolved by `podman run`
  # (auto-pulls from configured registries when a tag is missing locally,
  # or surfaces the registry error directly with proper exit code).
  # -------------------------------------------------------------------------
  if ! hermes_box__need; then
    return 1
  fi

  # -------------------------------------------------------------------------
  # Validate and normalize mounts. Resolve each path to its absolute, escaped
  # real path; ro sources must exist, rw sources we allow missing (we create).
  # -------------------------------------------------------------------------
  local -a vols=()
  local -a safe_roots=("/opt/data")
  local p abs

  for p in "${rw_mounts[@]}"; do
    abs="$(realpath -m "$p")"
    if [[ ! -e "$abs" ]]; then
      mkdir -p "$abs" || { echo "[hermes-box] could not create rw mount: $abs" >&2; return 1; }
    fi
    vols+=("-v" "$abs:$abs:rw")
    safe_roots+=("$abs")
  done

  for p in "${ro_mounts[@]}"; do
    abs="$(realpath -m "$p")"
    if [[ ! -e "$abs" ]]; then
      echo "[hermes-box] ro mount does not exist: $abs" >&2
      return 1
    fi
    vols+=("-v" "$abs:$abs:ro")
  done

  # -------------------------------------------------------------------------
  # State: the HERMES_HOME root, mounted at /opt/data. A plain host folder by
  # default (backup-friendly, never git-tracked); -s overrides it.
  # -------------------------------------------------------------------------
  state_dir="$(realpath -m "$state_dir")"
  mkdir -p "$state_dir"
  vols+=("-v" "$state_dir:/opt/data")

  # Migration aid: the old default was the named podman volume hermes-box-state.
  # Old volumes are owned by the rootless-podman subuid, so they are unreadable
  # directly — podman unshare is required to move them. The hint fires while the
  # state dir still looks un-migrated (no auth, no sessions).
  if ((state_explicit == 0)); then
    local vol_mount vol_files state_unmigrated
    if vol_mount="$(podman volume inspect "$hermes_box_state_volume" --format '{{.Mountpoint}}' 2>/dev/null)"; then
      if [[ -d "$vol_mount" ]] && [[ -r "$vol_mount" ]]; then
        vol_files="$(ls -A "$vol_mount" 2>/dev/null | wc -l)"
      else
        vol_files=1 # exists but unreadable as the host user: assume it has data
      fi
      state_unmigrated=1
      if [[ -e "$state_dir/auth.json" ]]; then
        state_unmigrated=0
      elif [[ -d "$state_dir/sessions" ]] && [[ -n "$(ls -A "$state_dir/sessions" 2>/dev/null)" ]]; then
        state_unmigrated=0
      fi
      if ((vol_files > 0 && state_unmigrated == 1)); then
        echo "[hermes-box] note: found data in the old named volume '$hermes_box_state_volume'" >&2
        echo "[hermes-box] note: state now defaults to a host folder; migrate it once with:" >&2
        echo "[hermes-box] note:   podman unshare cp -a \"$vol_mount/.\" \"$state_dir/\"" >&2
        echo "[hermes-box] note:   podman unshare chown -R 0:0 \"$state_dir\"" >&2
      fi
    fi
  fi

  # -------------------------------------------------------------------------
  # Knowledge: the agent's portable brain. Each subdir of the knowledge dir is
  # bind-mounted over the matching HERMES_HOME subdir, so Hermes autoloads and
  # manages them as its native dirs (new learned skills land in
  # knowledge/skills). The list comes from the config's knowledge_subdirs.
  # -------------------------------------------------------------------------
  knowledge_dir="$(realpath -m "$knowledge_dir")"
  local sub
  for sub in "${knowledge_subdirs[@]}"; do
    mkdir -p "$knowledge_dir/$sub"
    vols+=("-v" "$knowledge_dir/$sub:/opt/data/$sub:rw")
  done
  # Single knowledge files (e.g. SOUL.md) mounted at the matching HERMES_HOME
  # path. A missing file is skipped with a warning — never created as a dir.
  local kf
  for kf in "${knowledge_files[@]}"; do
    if [[ -f "$knowledge_dir/$kf" ]]; then
      vols+=("-v" "$knowledge_dir/$kf:/opt/data/$kf:rw")
    else
      echo "[hermes-box] warning: knowledge file '$knowledge_dir/$kf' not found, skipping its mount" >&2
    fi
  done

  # -------------------------------------------------------------------------
  # Projects: host directories mounted read-write under /projects (agent work
  # dirs, added to HERMES_WRITE_SAFE_ROOT). Plain items mount at
  # /projects/<basename>; from/to items let you relocate the target (a
  # relative `to` is under /projects, an absolute `to` is used as-is). Two
  # plain items with the same basename are a conflict — the `to:` override is
  # the escape hatch — and every final target must be unique.
  # -------------------------------------------------------------------------
  local -a proj_src=("${hermes_box_cfg_projects_src[@]}")
  local -a proj_tgt=("${hermes_box_cfg_projects_tgt[@]}")
  if ((${#proj_src[@]} > 0)); then
    local -a proj_targets=()
    local -A seen_basenames=()
    local i ps pt ptarget pbase
    for ((i = 0; i < ${#proj_src[@]}; i++)); do
      ps="$(realpath -m "${proj_src[$i]}")"
      pt="${proj_tgt[$i]}"
      if [[ -n "$pt" ]]; then
        if [[ "$pt" == /* ]]; then ptarget="$pt"; else ptarget="/projects/$pt"; fi
      else
        pbase="$(basename "$ps")"
        if [[ -n "${seen_basenames[$pbase]+x}" ]]; then
          echo "[hermes-box] project mount conflict: '$ps' and '${seen_basenames[$pbase]}' both map to /projects/$pbase — give one of them a 'to:' override" >&2
          return 1
        fi
        seen_basenames[$pbase]="$ps"
        ptarget="/projects/$pbase"
      fi
      proj_targets+=("$ptarget")
    done
    local -A seen_targets=()
    for ((i = 0; i < ${#proj_src[@]}; i++)); do
      ps="$(realpath -m "${proj_src[$i]}")"
      ptarget="${proj_targets[$i]}"
      if [[ -n "${seen_targets[$ptarget]+x}" ]]; then
        echo "[hermes-box] project mount conflict: '$ps' and '${seen_targets[$ptarget]}' both target $ptarget" >&2
        return 1
      fi
      seen_targets[$ptarget]="$ps"
      mkdir -p "$ps"
      vols+=("-v" "$ps:$ptarget:rw")
      safe_roots+=("$ptarget")
    done
  fi

  # -------------------------------------------------------------------------
  # Environment: write-safety sandbox, user overrides. The uid/gid story:
  # rootless podman runs with --userns=keep-id:uid=10000,gid=10000 so the
  # image's built-in hermes user (uid 10000, see the Dockerfile useradd)
  # maps straight to this host user — files Hermes writes are owned by us,
  # git works on mounted folders live, and stage2's chown block becomes a
  # no-op (its top-level $HERMES_HOME check sees uid 10000 == hermes uid).
  # Rootful podman gets the image's documented HERMES_UID/HERMES_GID remap.
  # -------------------------------------------------------------------------
  local rootless=0
  if [[ $(id -u) -ne 0 ]]; then
    rootless=1
  fi

  local -a envs=()
  if ((rootless == 0)); then
    envs+=("-e" "HERMES_UID=$(id -u)")
    envs+=("-e" "HERMES_GID=$(id -g)")
  fi

  if ((${#safe_roots[@]} > 0)); then
    local safe_root_joined
    safe_root_joined="$(IFS=:; echo "${safe_roots[*]}")"
    envs+=("-e" "HERMES_WRITE_SAFE_ROOT=$safe_root_joined")
  fi

  for e in "${extra_env[@]}"; do
    envs+=("-e" "$e")
  done

  # -------------------------------------------------------------------------
  # Assemble and run the podman command.
  # -------------------------------------------------------------------------
  local -a podman_args=("run")
  podman_args+=("--name" "$name")
  if ((keep == 0)); then
    podman_args+=("--rm")
  fi

  # Rootless: keep-id maps the image's built-in hermes uid (10000) to this
  # host user, so container-written files are ours from the start (see the
  # env block above for why HERMES_UID/HERMES_GID must NOT be passed then).
  if ((rootless == 1)); then
    podman_args+=("--userns" "keep-id:uid=10000,gid=10000")
  fi

  if ((want_tty == 1)); then
    podman_args+=("-it")
  fi

  if ((pull == 1)); then
    podman_args+=("--pull=always")
  fi

  if [[ -n "$network_mode" ]]; then
    podman_args+=("--network" "$network_mode")
  fi

  podman_args+=("-w" "$workdir")
  podman_args+=("${vols[@]}")
  podman_args+=("${envs[@]}")
  podman_args+=("$image")
  podman_args+=("${cmd[@]}")

  if ((debug == 1)); then
    printf '[hermes-box] ' >&2
    printf '%q ' "${podman_args[@]}" >&2
    printf '\n' >&2
  fi

  podman "${podman_args[@]}"
  local run_rc=$?

  # -------------------------------------------------------------------------
  # Ownership fixup (safety net). With keep-id the hermes user IS this host
  # user, so stage2's chowns and hermes' writes already land owned by us and
  # this is normally a no-op. It still catches stragglers written by
  # root-context processes (e.g. `docker exec`-style root writes): inside
  # `podman unshare` root IS this user, so chown 0:0 == chown
  # $(id -u):$(id -g). On rootful podman this is a plain chown.
  # -------------------------------------------------------------------------
  if ! podman container exists "$name" >/dev/null 2>&1; then
    if podman unshare true >/dev/null 2>&1; then
      podman unshare chown -R 0:0 "$state_dir" "$knowledge_dir" 2>/dev/null \
        && echo "[hermes-box] reclaimed ownership of state and knowledge folders" >&2
    else
      # Rootful podman (or unshare unavailable): plain chown works.
      chown -R "$(id -u):$(id -g)" "$state_dir" "$knowledge_dir" 2>/dev/null
    fi
  elif ((keep == 1)); then
    echo "[hermes-box] note: container kept running, ownership fixup skipped" >&2
    echo "[hermes-box] note: after stopping it, reclaim ownership with:" >&2
    echo "[hermes-box] note:   podman unshare chown -R 0:0 \"$state_dir\" \"$knowledge_dir\"" >&2
  fi

  return "$run_rc"
}

###############################################################################
# h — hermes baremetal
#
# Launch the host `hermes` CLI directly (no container), but with the exact
# same directories the config file declares for hermes-box. HERMES_HOME is
# the config's state_dir; the knowledge subfolders (skills, cron, ...) and
# files (SOUL.md) are symlinked into it, mirroring the bind mounts hermes-box
# sets up — that's how hermes, which expects one HERMES_HOME, reaches the
# "mixed" knowledge dir without a container.
#
# Usage:
#   h [OPTIONS] [--] [HERMES_ARGS...]
#
# Options:
#   -c, --config FILE   hermes-box.yml to read (same file hermes-box uses)
#   -s, --state DIR     override the state dir (default: from config)
#   -k, --knowledge DIR override the knowledge dir (default: from config)
#       --debug         print what h is about to run
#   -h, --help          show this help
#
# Everything after the options (or after --) is passed straight to hermes.
# The knowledge copy is authoritative: any real dir/file already in the state
# dir under a linked name is removed and replaced with a symlink (a one-time
# reconciliation for stale copies from pre-symlink runs).
###############################################################################
h() {
  local config_file="${HERMES_CONFIG:-${HERMES_BOX_CONFIG:-$hermes_box_config_file}}"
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
    echo "[h] config file not found: $config_file" >&2
    return 1
  fi
  hermes_box__load_config "$config_file" || return 1

  local state_dir="${hermes_box_cfg_state_dir:-$hermes_box_state_dir}"
  local knowledge_dir="${hermes_box_cfg_knowledge_dir:-$hermes_box_knowledge_dir}"
  local -a knowledge_subdirs=("${hermes_box_cfg_subdirs[@]}")
  if ((${#knowledge_subdirs[@]} == 0)); then
    knowledge_subdirs=("${hermes_box_knowledge_subdirs[@]}")
  fi
  local -a knowledge_files=("${hermes_box_cfg_files[@]}")
  if ((${#knowledge_files[@]} == 0)); then
    knowledge_files=("${hermes_box_knowledge_files[@]}")
  fi
  local -a rw_mounts=("${hermes_box_cfg_rw[@]}")
  local -a proj_src=("${hermes_box_cfg_projects_src[@]}")

  local debug=0
  local -a cmd=()
  local arg=""
  while (($# > 0)); do
    arg="$1"
    shift
    case "$arg" in
      --)
        cmd+=("$@")
        break
        ;;
      -c | --config)
        if (($# == 0)); then echo "[h] $arg needs a FILE" >&2; return 1; fi
        shift
        ;;
      -s | --state)
        if (($# == 0)); then echo "[h] $arg needs a DIR" >&2; return 1; fi
        state_dir="$1"
        shift
        ;;
      -k | --knowledge)
        if (($# == 0)); then echo "[h] $arg needs a DIR" >&2; return 1; fi
        knowledge_dir="$1"
        shift
        ;;
      --debug)
        debug=1
        ;;
      -h | --help)
        sed -n '/^# h — hermes baremetal/,/^# The symlinks are created/p' "$DOTFILES/bash/helpers/hermes.sh" |
          sed 's/^# \{0,1\}//' | sed '/^$/d'
        return 0
        ;;
      -*)
        echo "[h] unknown option: $arg" >&2
        return 1
        ;;
      *)
        cmd=("$arg" "$@")
        break
        ;;
    esac
  done

  # Env overrides (canonical names), same precedence as hermes-box.
  if [[ -n "${HERMES_STATE_DIR:-}" ]]; then
    state_dir="$HERMES_STATE_DIR"
  elif [[ -n "${HERMES_BOX_STATE_DIR:-}" ]]; then
    state_dir="$HERMES_BOX_STATE_DIR"
  fi
  if [[ -n "${HERMES_KNOWLEDGE_DIR:-}" ]]; then
    knowledge_dir="$HERMES_KNOWLEDGE_DIR"
  elif [[ -n "${HERMES_BOX_KNOWLEDGE:-}" ]]; then
    knowledge_dir="$HERMES_BOX_KNOWLEDGE"
  fi

  local hermes_bin="${HERMES_BIN:-}"
  if [[ -z "$hermes_bin" ]]; then
    hermes_bin="$(command -v hermes)" || {
      echo "[h] hermes not found on PATH (install it or set HERMES_BIN)" >&2
      return 1
    }
  fi

  state_dir="$(realpath -m "$state_dir")"
  knowledge_dir="$(realpath -m "$knowledge_dir")"
  mkdir -p "$state_dir"

  # Symlink knowledge subfolders/files into the state dir (the baremetal
  # equivalent of hermes-box's bind mounts). The knowledge copy is
  # authoritative: any real dir/file already in the state dir is removed and
  # replaced with a symlink, so baremetal hermes reads and writes the exact
  # same folders the container mounts.
  local sub kf link
  for sub in "${knowledge_subdirs[@]}"; do
    mkdir -p "$knowledge_dir/$sub"
    link="$state_dir/$sub"
    if [[ -L "$link" ]]; then
      [[ "$(readlink "$link")" == "$knowledge_dir/$sub" ]] || ln -sfn "$knowledge_dir/$sub" "$link"
    elif [[ -e "$link" ]]; then
      echo "[h] replacing stale $link with a link to knowledge/$sub (knowledge is authoritative)" >&2
      rm -rf "$link"
      ln -s "$knowledge_dir/$sub" "$link"
    else
      ln -s "$knowledge_dir/$sub" "$link"
    fi
  done
  for kf in "${knowledge_files[@]}"; do
    if [[ ! -f "$knowledge_dir/$kf" ]]; then
      echo "[h] warning: knowledge file '$knowledge_dir/$kf' not found, skipping" >&2
      continue
    fi
    link="$state_dir/$kf"
    if [[ -L "$link" ]]; then
      [[ "$(readlink "$link")" == "$knowledge_dir/$kf" ]] || ln -sfn "$knowledge_dir/$kf" "$link"
    elif [[ -e "$link" ]]; then
      echo "[h] replacing stale $link with a link to knowledge/$kf (knowledge is authoritative)" >&2
      rm -f "$link"
      ln -s "$knowledge_dir/$kf" "$link"
    else
      ln -s "$knowledge_dir/$kf" "$link"
    fi
  done

  # Write-safe roots on the host: state, knowledge, rw mounts and projects.
  local -a safe=("$state_dir" "$knowledge_dir")
  local p
  for p in "${rw_mounts[@]}"; do
    safe+=("$(realpath -m "$p")")
  done
  for p in "${proj_src[@]}"; do
    safe+=("$(realpath -m "$p")")
  done
  local safe_joined
  safe_joined="$(IFS=:; echo "${safe[*]}")"

  if ((debug == 1)); then
    printf '[h] HERMES_HOME=%s\n' "$state_dir" >&2
    printf '[h] HERMES_WRITE_SAFE_ROOT=%s\n' "$safe_joined" >&2
    printf '[h] exec ' >&2
    printf '%q ' "$hermes_bin" "${cmd[@]}" >&2
    printf '\n' >&2
  fi

  export HERMES_HOME="$state_dir"
  export HERMES_WRITE_SAFE_ROOT="$safe_joined"
  exec "$hermes_bin" "${cmd[@]}"
}
