#!/usr/bin/env bash
# Verifies all systemd user services of a deployed stack are stable and its URLs answer.
# Expected units and URLs are written to /etc/nps-test at build time.
set -uo pipefail

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/1000}"

# Assemble a usable PATH for the su session.
export PATH="${HOME}/.nix-profile/bin:/run/current-system/sw/bin:/nix/var/nix/profiles/default/bin:/usr/bin:/bin:${PATH:-}"

EXPECTED_UNITS_FILE="/etc/nps-test/expected-units"
URLS_FILE="/etc/nps-test/urls"
CHECK_CONF_FILE="${NPS_TEST_CHECK_CONF:-/etc/nps-test/check.conf}"
# shellcheck source=/dev/null
[ -f "$CHECK_CONF_FILE" ] && . "$CHECK_CONF_FILE"
WAIT_TIMEOUT="${WAIT_TIMEOUT:-600}"
STABILITY_GRACE="${STABILITY_GRACE:-60}"
VM_ADDRESS="${VM_ADDRESS:-192.168.1.1}"

log() { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$*"; }
fail() {
  log "FAIL: $*"
  exit 1
}

# Dump diagnostics for a failing unit: unit status and the last 200 journal
# lines. Container output is captured into the journal by systemd, so this
# covers both systemd lifecycle messages and container output.
dump_unit_logs() {
  local unit="$1"
  systemctl --user status "$unit" --no-pager || true
  journalctl --user -u "$unit" -n 200 --no-pager || true
}

wait_for_unit() {
  local unit="$1"
  local expected_substate="${2:-running}"
  local timeout="${3:-$WAIT_TIMEOUT}"

  log "waiting for ${unit} (${expected_substate}) with ${timeout}s remaining"
  # shellcheck disable=SC2016
  timeout "$timeout" bash -c '
    while :; do
      state="$(systemctl --user show -p ActiveState --value "$1")"
      substate="$(systemctl --user show -p SubState --value "$1")"
      # A non-existing unit stays "inactive" forever, so check LoadState too.
      load="$(systemctl --user show -p LoadState --value "$1")"
      [ -n "$state" ] || { echo "unit $1 does not exist" >&2; exit 1; }
      [ "$load" = "not-found" ] && { echo "unit $1 does not exist" >&2; exit 1; }
      [ "$state" = "active" ] && [ "$substate" = "$2" ] && exit 0
      [ "$state" = "failed" ] && { echo "unit $1 reached failed state" >&2; exit 1; }
      sleep 5
    done
  ' _ "$unit" "$expected_substate" || {
    log "=== ${unit} did not become active (${expected_substate}) within ${timeout}s ==="
    dump_unit_logs "$unit"
    fail "unit ${unit} not active (${expected_substate})"
  }
  log "unit ${unit} is active (${expected_substate})"
}

[ -f "$EXPECTED_UNITS_FILE" ] || fail "expected units file ${EXPECTED_UNITS_FILE} does not exist"
[ -f "$URLS_FILE" ] || fail "URLs file ${URLS_FILE} does not exist"

mapfile -t UNITS < "$EXPECTED_UNITS_FILE"
URL_TIMEOUT=60

# An empty list is a deliberate opt-out (`npsTest.expectedUnits = []`).
if [ "${#UNITS[@]}" -eq 0 ]; then
  log "no expected units in ${EXPECTED_UNITS_FILE}, skipping unit checks"
  STABILITY_GRACE=0
  # The containers may still be pulling their images.
  URL_TIMEOUT="$WAIT_TIMEOUT"
else
  log "checking ${#UNITS[@]} unit(s): $(printf '%s ' "${UNITS[@]}")"
fi

# All units share a single deadline: WAIT_TIMEOUT total, not per unit.
START_TS="$(date +%s)"
for unit in "${UNITS[@]}"; do
  remaining=$(( WAIT_TIMEOUT - ($(date +%s) - START_TS) ))
  if [ "$remaining" -le 0 ]; then
    log "=== global ${WAIT_TIMEOUT}s timeout exceeded while waiting for ${unit} ==="
    dump_unit_logs "$unit"
    fail "global ${WAIT_TIMEOUT}s timeout exceeded waiting for ${unit}"
  fi
  wait_for_unit "$unit" running "$remaining"
done

# Snapshot NRestarts baseline (a unit may restart once during startup).
declare -A BASELINE_RESTARTS
for unit in "${UNITS[@]}"; do
  BASELINE_RESTARTS["$unit"]="$(systemctl --user show -p NRestarts --value "$unit")"
done

# Re-check: must still be active, running, no new restarts.
sleep "$STABILITY_GRACE"
for unit in "${UNITS[@]}"; do
  substate="$(systemctl --user show -p SubState --value "$unit")"
  state="$(systemctl --user show -p ActiveState --value "$unit")"
  restarts="$(systemctl --user show -p NRestarts --value "$unit")"
  baseline="${BASELINE_RESTARTS["$unit"]}"
  if [ "$state" != "active" ] || [ "$substate" != "running" ] || [ "$restarts" != "$baseline" ]; then
    log "=== unit ${unit} is not stable after ${STABILITY_GRACE}s grace period ==="
    dump_unit_logs "$unit"
    fail "unit ${unit} not stable after grace period (state=${state}, substate=${substate}, restarts=${restarts}, baseline=${baseline})"
  fi
  log "unit ${unit} stable: active (running), ${restarts} restarts"
done

# Prints the HTTP status once the URL answers. 502/503/504 mean that Traefik cannot
# reach the backend, further statuses to retry on are passed as arguments.
# Connections always go to the VM, regardless of DNS and nps.hostIP4Address. Not to
# 127.0.0.1, which Traefik's private middleware rejects.
probe_url() {
  local container="$1" url="$2" code err
  shift 2
  while :; do
    read -r code err < <(curl -ks -o /dev/null --max-time 5 --connect-to "::${VM_ADDRESS}:" \
      -w '%{http_code} %{errormsg}\n' "$url")
    case " 000 502 503 504 $* " in
      *" ${code} "*) ;;
      *) break ;;
    esac
    if [ "$(date +%s)" -ge "$DEADLINE" ]; then
      dump_unit_logs "podman-${container}.service"
      fail "${container}: ${url} not reachable (HTTP ${code}${err:+, ${err}})"
    fi
    sleep 3
  done
  log "${container}: ${url} answered with HTTP ${code}"
}

# All URLs share a single deadline.
mapfile -t URLS < "$URLS_FILE"
DEADLINE=$(( $(date +%s) + URL_TIMEOUT ))
for entry in "${URLS[@]}"; do
  read -r container url route_url <<< "$entry"
  # Traefik answers unrouted hosts with a 404 that looks like one of the backend, so
  # ask its API whether the service is registered.
  [ -n "$route_url" ] && probe_url "$container" "$route_url" 404
  probe_url "$container" "$url"
done

log "SUCCESS: all ${#UNITS[@]} unit(s) and ${#URLS[@]} URL(s) of the stack are up"
