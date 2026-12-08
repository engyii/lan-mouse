#!/usr/bin/env bash
# Deploy the Steam Frame build of lan-mouse.
# Usage: scripts/deploy-frame.sh [host]   (default host: steamos@frame)
#        SSH_OPTS="-o HostKeyAlias=frame" scripts/deploy-frame.sh steamos@192.0.2.33
#
# Installs, all under the remote user's home (no root needed):
#   ~/.local/bin/lan-mouse                      from dist/frame/lan-mouse
#   ~/.local/share/lan-mouse-frame/             measurement tools (scripts/frame/*.py, *.sh) and uinput_smoke
#   ~/.config/lan-mouse/config.toml             from frame/config.toml (only if absent, unless FORCE_CONFIG=1)
#   ~/.config/systemd/user/lan-mouse.service    from frame/lan-mouse.service
# Then reloads systemd --user and restarts the unit if it is enabled.
set -euo pipefail

host="${1:-steamos@frame}"
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
bin="$repo/dist/frame/lan-mouse"
# extra ssh/scp options, e.g. SSH_OPTS="-o HostKeyAlias=frame" when using the IP
read -r -a extra_opts <<< "${SSH_OPTS:-}"
ssh_opts=(-o BatchMode=yes "${extra_opts[@]}")

[[ -x "$bin" ]] || { echo "missing $bin; run scripts/build-frame.sh first" >&2; exit 1; }

ssh "${ssh_opts[@]}" "$host" 'mkdir -p ~/.local/bin ~/.local/share/lan-mouse-frame ~/.config/lan-mouse ~/.config/systemd/user'
scp "${ssh_opts[@]}" -q "$bin" "$host:.local/bin/lan-mouse.new"
ssh "${ssh_opts[@]}" "$host" 'chmod 0755 ~/.local/bin/lan-mouse.new && mv -f ~/.local/bin/lan-mouse.new ~/.local/bin/lan-mouse'

shopt -s nullglob
tools=("$repo"/scripts/frame/*.py "$repo"/scripts/frame/*.sh "$repo"/dist/frame/uinput_smoke)
(( ${#tools[@]} )) && scp "${ssh_opts[@]}" -q "${tools[@]}" "$host:.local/share/lan-mouse-frame/"

if [[ -f "$repo/frame/config.toml" ]]; then
  if [[ "${FORCE_CONFIG:-0}" == 1 ]] || ! ssh "${ssh_opts[@]}" "$host" 'test -e ~/.config/lan-mouse/config.toml'; then
    scp "${ssh_opts[@]}" -q "$repo/frame/config.toml" "$host:.config/lan-mouse/config.toml"
  else
    echo "keeping existing remote config.toml (FORCE_CONFIG=1 to overwrite)"
  fi
fi
if [[ -f "$repo/frame/lan-mouse.service" ]]; then
  scp "${ssh_opts[@]}" -q "$repo/frame/lan-mouse.service" "$host:.config/systemd/user/lan-mouse.service"
  ssh "${ssh_opts[@]}" "$host" 'systemctl --user daemon-reload && if systemctl --user -q is-enabled lan-mouse.service; then systemctl --user restart lan-mouse.service; fi'
fi

ssh "${ssh_opts[@]}" "$host" '~/.local/bin/lan-mouse --version | grep -E "^(lan-mouse|branch|commit_hash|build_env)"'
