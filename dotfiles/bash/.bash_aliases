#
# General development =============================


vim() {
  if command -v nvim >/dev/null 2>&1; then
    nvim "$@"
  else
    command vim "$@"
  fi
}
edit-aliases() {
  local root="${DOTFILES_ROOT:-/etc/nixos}"
  vim "$root/dotfiles/bash/.bash_aliases" && source "$root/dotfiles/bash/.bash_aliases"
}
alias docker-ps='docker ps -a --format "table {{.Names}}\t{{.Ports}}\t{{.Status}}"'
alias myip='curl ifconfig.me'
unalias nebius 2>/dev/null || true
nebius() (
  # promptui miscounts wrapped rows when project names exceed the terminal width.
  if [[ -t 1 && ${1-} == profile && ( ${2-} == create || ${2-} == update ) ]]; then
    tput rmam
    trap 'tput smam' EXIT
  fi
  command nebius --config "$HOME/.config/.nebius/config.yaml" "$@"
)

# get current branch name if in a git repo
git_current_branch() {
    git rev-parse --git-dir >/dev/null 2>&1 || return 0

    local branch

    branch=$(git branch --show-current 2>/dev/null)

    if [[ -z "$branch" ]]; then
        branch=$(git rev-parse --short HEAD 2>/dev/null)
    fi

    if [[ -z "$branch" ]]; then
        branch="no-commits"
    fi

    printf ' (%s) ' "$branch"
}

git_current_branch_short() {
    git rev-parse --git-dir >/dev/null 2>&1 || return 0

    local branch

    branch=$(git branch --show-current 2>/dev/null)

    if [[ -z "$branch" ]]; then
        branch=$(git rev-parse --short HEAD 2>/dev/null)
    fi

    if [[ -z "$branch" ]]; then
        branch="no-commits"
    fi

    printf ' (%.8s) ' "$branch"
}

# Get if dev shell is active
function __dev_shell_prompt() {
  if [ -n "$NIX_DEV_SHELL_NAME" ]; then
    printf "[%s] " "$NIX_DEV_SHELL_NAME"
  fi
}

__dev_shell_prompt_short() {
    if [[ -n "$NIX_DEV_SHELL_NAME" ]]; then
        printf '[%.8s] ' "$NIX_DEV_SHELL_NAME"
    fi
}

export PS1='\n\[\033[1;34m\]$(__dev_shell_prompt_short)\[\033[1;32m\][\[\e]0;\u@\h: \W\a\]\u@\h:\W]\[\033[1;33m\]$(git_current_branch_short)\[\033[1;32m\]\$\[\033[0m\] '

vfile() { local f; f=$(rg --files | rg "$1" | head -n 1); [ -n "$f" ] && nvim "$f"; }


vcontent() { local f; f=$(rg -l -- "$1" | head -n 1); [ -n "$f" ] && nvim "$f"; }

# if I need an even shorter PS1
# export PS1='\n\[\033[1;34m\]$(__dev_shell_prompt_short)\[\033[1;32m\]\W\[\033[1;33m\]$(git_current_branch_short)\[\033[0m\]\$ '

# 3 profiles of Codex
# 1. cliproxy: default, daily driver, uses CLI Proxy API as upstream provider and telemetry is collected
# 2. <default>: uses OAuth to ChatGPT directly and is mostly left with the stock tools.
# 3. codex-custom: experiment with several new MCPs. Used rarely and a great space to experiment.

alias codex-danger='codex --dangerously-bypass-approvals-and-sandbox'
# Unalias before defining functions, including when this file is sourced again.
unalias co codex-stock claude claude-stock pi pi-stock 2>/dev/null || true

# Keep credentials and telemetry out of the parent shell and stock launches.
agent-otel-run() {
  "${DOTFILES_ROOT:-/etc/nixos}/scripts/agent-otel-run" "$@"
}
co() {
  # The shared daemon must not reuse a stock process's telemetry environment.
  agent-otel-run codex --dangerously-bypass-approvals-and-sandbox --no-daemon --profile cliproxy "$@"
}
codex-stock() {
  agent-otel-run --stock codex --dangerously-bypass-approvals-and-sandbox "$@"
}
claude() {
  "${DOTFILES_ROOT:-/etc/nixos}/scripts/t3-claude-proxy" "$@"
}
claude-stock() {
  agent-otel-run --stock claude "$@"
}
pi() {
  agent-otel-run pi "$@"
}
pi-stock() {
  agent-otel-run --stock pi "$@"
}
alias codex-custom='codex --yolo --profile codex-custom'
alias oc='opencode-danger'
alias cc='claude --dangerously-skip-permissions'

last-cost-co() {
  uv run python "${DOTFILES_ROOT:-/etc/nixos}/scripts/codex-last-cost.py" "$@"
}



last-cost-pi() {
  uv run python "${DOTFILES_ROOT:-/etc/nixos}/scripts/pi-last-cost.py" "$@"
}



alias opencode-danger='opencode --agent --auto-approve'

# Browsing ===================================

# temp profile browsing for choem to avoid needing to manually
# override security policies on a persistent chrome profile
alias workaround-tmp-chromium='chromium --user-data-dir="$(mktemp -d)"'

# restart noctalia shell if panel / etc is misbehaving.
alias workaround-noctalia='pkill -TERM -f "(^|/)noctalia$" 2>/dev/null || true; sleep 1;
  noctalia --daemon'

# NixOS =========================================

# These work from any directory. Without a "#<host>" suffix, nixos-rebuild
# picks nixosConfigurations.<current hostname> from the flake.

# build only (no root needed); leaves ./result in the current directory
alias n-build='nixos-rebuild build --flake "${DOTFILES_ROOT:-/etc/nixos}" --max-jobs 2 --cores 4'
alias n-dry-build='nixos-rebuild dry-build --flake "${DOTFILES_ROOT:-/etc/nixos}"'

# evaluate every flake output (all hosts, homes, checks) without building
alias n-check='nix flake check --no-build "${DOTFILES_ROOT:-/etc/nixos}"'

# build and set as default boot but don't activate it rn
alias n-boot='sudo nixos-rebuild boot --flake "${DOTFILES_ROOT:-/etc/nixos}"'

# build and activate this gen rn, but dont make it default boot yet
alias n-test='sudo nixos-rebuild test --flake "${DOTFILES_ROOT:-/etc/nixos}"'

# build, activate it, and make default boot
alias n-switch='sudo nixos-rebuild switch --flake "${DOTFILES_ROOT:-/etc/nixos}" --max-jobs 2 --cores 4'

# Reconcile the live home-directory links without rebuilding NixOS.
dotfiles-stow() {
  "${DOTFILES_ROOT:-/etc/nixos}/scripts/stow-dotfiles.sh" "$@"
}

dotfiles-stow-dry-run() {
  "${DOTFILES_ROOT:-/etc/nixos}/scripts/stow-dotfiles.sh" --dry-run "$@"
}

dotfiles-unstow() {
  "${DOTFILES_ROOT:-/etc/nixos}/scripts/stow-dotfiles.sh" --delete "$@"
}

# Update flake inputs; build j2 without activating it.
alias n-update="nix flake update" # use sudo if /etc/nixos not owned by user
alias n-update-home="nix flake update nixpkgs home-manager && nix build '.#nixosConfigurations.j2.config.system.build.toplevel' --no-link --max-jobs 2 --cores 4"

# Misc apps =======================================

alias technic='(cd "$HOME/apps/gaming/technic" && nix shell --inputs-from "${DOTFILES_ROOT:-/etc/nixos}" nixpkgs#jdk8 -c steam-run java -jar TechnicLauncher.jar)'

public-upload-file() {
  if (( $# < 1 || $# > 2 )); then
    printf 'Usage: public-upload-file LOCAL_FILE [REMOTE_FILENAME]\n' >&2
    return 2
  fi

  if [[ ! -f "$1" ]]; then
    printf 'File not found: %s\n' "$1" >&2
    return 1
  fi

  if [[ -z "${PUBLIC_BUCKET:-}" ]]; then
    printf 'PUBLIC_BUCKET must be set and nonempty.\n' >&2
    return 1
  fi

  local filename="${2:-${1##*/}}"
  local destination="${PUBLIC_BUCKET%/}/$filename"

  rclone copyto --progress -- "$1" "$destination" &&
    rclone link -- "$destination"
}


# Add boat.dev cli to path
export PATH="/home/saleh/.ascii/bin:$PATH"

# tmux ===========================================

# List tmux-resurrect saves, oldest first, with the sessions in each.
# "*" marks the save that Ctrl-b Ctrl-r and Continuum's auto-restore will use.
tmux-saves() {
  local dir="$HOME/.tmux/resurrect" last file sessions mark
  local -a files=("$dir"/tmux_resurrect_*.txt)
  if [[ ! -e "${files[0]}" ]]; then
    printf 'No tmux-resurrect saves in %s\n' "$dir"
    return 1
  fi

  last=$(readlink "$dir/last" 2>/dev/null)
  for file in "${files[@]}"; do
    sessions=$(awk -F'\t' '$1 == "pane" && !seen[$2]++ { printf "%s%s", sep, $2; sep = ", " }' "$file")
    mark=' '
    [[ ${file##*/} == "$last" ]] && mark='*'
    printf '%s %s  %s\n' "$mark" "${file##*/}" "$sessions"
  done
}

# Delete every tmux-resurrect save after confirmation, to start fresh.
tmux-saves-clear() {
  local dir="$HOME/.tmux/resurrect" reply
  tmux-saves || return 0
  read -r -p 'Delete all of these saves? [y/N] ' reply
  if [[ $reply != [yY] ]]; then
    printf 'Kept.\n'
    return 1
  fi
  rm -f -- "$dir"/tmux_resurrect_*.txt "$dir/last"
  printf 'Deleted.\n'
}


# Misc notes ==============================
# wireplumber failing around ALSA device handling causing CPU to overheat?
# Do `systemctl --user restart wireplumber`
alias workaround-wp="systemctl --user restart wireplumber"

# Recover the MediaTek MT7922 if mt7921e stops scanning or associating.
alias workaround-wifi='sudo modprobe -r mt7921e && sudo modprobe mt7921e && sleep 3 && nmcli device wifi rescan ifname wlp2s0 && nmcli -f SSID,SIGNAL,SECURITY device wifi list ifname wlp2s0'

# Keep one active Wi-Fi and Ethernet link connected; switch route priority.
net-prefer() {
  local wifi_device eth_device wifi_profile eth_profile
  local wifi_metric eth_metric target="${1:-status}"

  wifi_device=$(nmcli -t --escape no -f DEVICE,TYPE,STATE device status \
    | awk -F: '$2 == "wifi" && $3 == "connected" { print $1 }')
  eth_device=$(nmcli -t --escape no -f DEVICE,TYPE,STATE device status \
    | awk -F: '$2 == "ethernet" && $3 == "connected" { print $1 }')

  if [[ -z "$wifi_device" || "$wifi_device" == *$'\n'* \
    || -z "$eth_device" || "$eth_device" == *$'\n'* ]]; then
    printf 'Exactly one Wi-Fi and one Ethernet device must be connected.\n' >&2
    return 1
  fi

  wifi_profile=$(nmcli -g GENERAL.CONNECTION device show "$wifi_device") || return
  eth_profile=$(nmcli -g GENERAL.CONNECTION device show "$eth_device") || return

  if [[ "$target" == "toggle" ]]; then
    if ip -4 route get 1.1.1.1 | grep -q "dev $eth_device"; then
      target="wifi"
    else
      target="ethernet"
    fi
  fi

  case "$target" in
    wifi)  wifi_metric=100; eth_metric=600 ;;
    eth|ethernet) target="ethernet"; wifi_metric=600; eth_metric=100 ;;
    status)
      ip -4 route get 1.1.1.1
      return
      ;;
    *) printf 'Usage: net-prefer {wifi|ethernet|toggle|status}\n' >&2; return 2 ;;
  esac

  nmcli connection modify "$wifi_profile" \
    ipv4.route-metric "$wifi_metric" ipv6.route-metric "$wifi_metric" || return
  nmcli connection modify "$eth_profile" \
    ipv4.route-metric "$eth_metric" ipv6.route-metric "$eth_metric" || return
  # Reactivate one at a time so NetworkManager refreshes same-subnet routes;
  # the other link remains available throughout the switch.
  if [[ "$target" == "wifi" ]]; then
    nmcli connection up "$eth_profile" ifname "$eth_device" >/dev/null || return
    nmcli connection up "$wifi_profile" ifname "$wifi_device" >/dev/null || return
  else
    nmcli connection up "$wifi_profile" ifname "$wifi_device" >/dev/null || return
    nmcli connection up "$eth_profile" ifname "$eth_device" >/dev/null || return
  fi

  printf 'Preferred path: %s\n' "$target"
  ip -4 route get 1.1.1.1
}
alias net-toggle='net-prefer toggle'

# workaround loss of tmux bindings
# `tmux detach` then `tmux a`
# `printf '\033c'`
# `reset`
# `tmux refresh-client`
