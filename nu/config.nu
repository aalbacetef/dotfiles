# config.nu — nushell configuration

# ── prompt ──────────────────────────────────────────────

# get git branch name
def git-branch-name [] {
  let raw = (try { git status -b -s | lines | where {|| $in =~ "^##" } } catch { [] })
  if ($raw | is-empty) { "" } else {
    $raw | first | str replace "## " "" | str replace --regex '\.\.\..*' ""
  }
}

# get git status counts
def git-status-info [] {
  let st = (try { git status --porcelain | lines } catch { [] })
  let added = ($st | where {|| $in =~ "^ ?A" } | length)
  let modified = ($st | where {|| $in =~ "^ ?M" } | length)
  let renamed = ($st | where {|| $in =~ "^ ?R" } | length)
  let deleted = ($st | where {|| $in =~ "^ ?D" } | length)
  let untracked = ($st | where {|| $in =~ "^ ?\\?\\?" } | length)

  let branch = (git-branch-name)
  if ($branch | is-empty) { "" } else {
    $"[ git ~ ($branch)  || Add: ($added) Mod: ($modified + $renamed) Del: ($deleted) Unt: ($untracked) ]"
  }
}

$env.PROMPT_COMMAND = {||
  let host = (sys host | get name | str trim)
  let files = (try { ls | length } catch { 0 })
  let nix = (if ($env.IN_NIX_SHELL? | is-not-empty) { "(nix develop)" } else { "" })
  let git = (git-status-info)

  let line1 = $"(ansi green_bold)(whoami)@($host)(ansi reset) (ansi red)(date now | format date '%H:%M:%S')(ansi reset) (ansi yellow)files: ($files)(ansi reset) (ansi grey)($nix)(ansi reset)"
  let line2 = $"~> (ansi blue_bold)(pwd)(ansi reset)"
  let line3 = $"(ansi grey)($git)(ansi reset)"

  $"($line1)\n($line2)\n($line3)\n"
}

$env.PROMPT_MULTILINE_INDICATOR = {|| $"(ansi cyan_bold)>::(ansi reset) " }

# ── aliases ─────────────────────────────────────────────

# git
alias gs = git status
alias glast = git log -n 1 -p -v
alias gd = git diff

# general
alias l = ls

# dotenvx
alias dx = dotenvx
alias dxr = dotenvx run

# k8s
alias kubectl = kubecolor
alias k = kubecolor

# ── custom commands ─────────────────────────────────────

def "nix-search" [...args: string] { nix search nixpkgs ...$args }

# ── config ──────────────────────────────────────────────

$env.config = {
  edit_mode: emacs

  history: {
    max_size: 50000
    sync_on_enter: true
  }

  completions: {
    case_sensitive: false
    quick: true
    partial: true
    algorithm: fuzzy
  }

  color_config: {
    separator: dark_gray
    leading_trailing_space_bg: { attr: n }
    header: green_bold
    date: yellow
  }
}
