#!/usr/bin/env bash
# Check the lan-mouse setup on the Steam Frame. Non-destructive: it only reads state.
#
# Usage: scripts/test-frame.sh [--interactive] [host]   (default host: steamos@frame)
#   If the host's name does not resolve, it falls back to 192.0.2.33 with
#   HostKeyAlias=frame (FRAME_IP overrides the address).
#   --interactive  also asks you to move the laptop pointer across the left
#                  screen edge, samples the Frame pointer for 30 s and checks
#                  the Frame's lan-mouse journal for a connection.
# Exit status: 0 if every check passed, 1 otherwise.
set -uo pipefail

interactive=0
host=""
for a in "$@"; do
  case "$a" in
    --interactive) interactive=1 ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) host="$a" ;;
  esac
done
host="${host:-steamos@frame}"
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ssh_opts=(-o BatchMode=yes -o ConnectTimeout=8)
failures=0

pass() { printf 'PASS  %s\n' "$1"; }
fail() { printf 'FAIL  %s\n' "$1"; failures=$((failures + 1)); }
check() { # check <label> <command...>: PASS if the command succeeds
  local label="$1"; shift
  if out="$("$@" 2>&1)"; then pass "$label${out:+: $out}"; else fail "$label${out:+: $out}"; fi
}

# fall back to the IP when the name does not resolve on this machine
name="${host#*@}"
if ! getent hosts "$name" >/dev/null 2>&1 && [[ ! "$name" =~ ^[0-9.]+$ ]]; then
  ip="${FRAME_IP:-192.0.2.33}"
  echo "note: '$name' does not resolve; using ${host%@*}@$ip with HostKeyAlias=$name"
  ssh_opts+=(-o "HostKeyAlias=$name")
  host="${host%@*}@$ip"
fi
remote() { ssh "${ssh_opts[@]}" "$host" "$@"; }

# --- non-interactive checks ---------------------------------------------------
if remote true 2>/dev/null; then
  pass "Frame reachable over SSH ($host)"
else
  fail "Frame reachable over SSH ($host)"
  echo "stopping: the remaining checks need SSH"
  exit 1
fi

check "lan-mouse --version on the Frame" \
  remote '~/.local/bin/lan-mouse --version | grep -E "^(lan-mouse|commit_hash)" | tr "\n" " "'
check "user unit lan-mouse.service active" remote 'systemctl --user is-active lan-mouse.service'
check "user unit lan-mouse.service enabled" remote 'systemctl --user is-enabled lan-mouse.service'
check "UDP 4242 listening" remote 'ss -Hulpn "sport = :4242" | grep -q lan-mouse && echo "lan-mouse on :4242"'
check "uinput device \"lan-mouse virtual input\" present" \
  remote 'grep -A4 "N: Name=\"lan-mouse virtual input\"" /proc/bus/input/devices | grep -o "event[0-9]*"'
check "uinput device tagged as mouse and keyboard by udev" \
  remote 'ev=$(grep -A4 "N: Name=\"lan-mouse virtual input\"" /proc/bus/input/devices | grep -o "event[0-9]*" | head -1)
          p=$(udevadm info -q property "/dev/input/$ev")
          grep -q "^ID_INPUT_MOUSE=1" <<<"$p" && grep -q "^ID_INPUT_KEYBOARD=1" <<<"$p" && echo "ID_INPUT_MOUSE=1 ID_INPUT_KEYBOARD=1"'

if command -v lan-mouse >/dev/null 2>&1; then
  if entry="$(lan-mouse cli list 2>&1 | grep -E '192\.168\.1\.33|frame')"; then
    pass "laptop client entry for the Frame: $entry"
  else
    fail "laptop client entry for the Frame (lan-mouse cli list: $(lan-mouse cli list 2>&1 | tr '\n' ' '))"
  fi
else
  fail "laptop client entry for the Frame: lan-mouse not installed on this machine"
fi

# --- interactive end-to-end check ---------------------------------------------
if (( interactive )); then
  echo
  echo ">>> move the mouse across the left edge now (sampling the Frame pointer for 30 s)"
  since="$(remote 'date "+%Y-%m-%d %H:%M:%S"')"
  # xstate.py is sent over stdin once and run every second on the Frame
  samples="$(remote 'S=$(cat); for i in $(seq 30); do python3 -c "$S" :0 :1 | tr "\n" " "; echo; sleep 1; done' \
    < "$repo/scripts/frame/xstate.py")"
  first="$(head -1 <<<"$samples" | grep -o 'pointer=([0-9,-]*)' | tr '\n' ' ')"
  last="$(tail -1 <<<"$samples" | grep -o 'pointer=([0-9,-]*)' | tr '\n' ' ')"
  distinct="$(grep -o 'pointer=([0-9,-]*)' <<<"$samples" | sort -u | wc -l)"
  if (( distinct > 2 )); then
    pass "Frame pointer moved: first [$first] last [$last], $distinct distinct positions"
  else
    fail "Frame pointer did not move: [$first] -> [$last]"
  fi
  log="$(remote "journalctl --user -u lan-mouse.service --since '$since' --no-pager -o cat" 2>&1)"
  if conn="$(grep -E 'dtls client connected|entered this device' <<<"$log" | head -2 | tr '\n' ' ')" && [[ -n "$conn" ]]; then
    pass "connection in the Frame journal since $since: $conn"
  else
    fail "no connection in the Frame journal since $since"
  fi
fi

echo
if (( failures )); then echo "RESULT: $failures check(s) failed"; exit 1; fi
echo "RESULT: all checks passed"
