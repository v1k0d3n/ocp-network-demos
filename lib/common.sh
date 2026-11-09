#!/usr/bin/env bash
# Shared helpers. Sourced by bin/labs and by each lab's verify.sh.
# Bash 3.2 compatible (macOS default shell) - no associative arrays or mapfile.
set -euo pipefail

OND_ROOT="${OND_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
OND_LABEL_PREFIX="ocp-network-demos"
OND_MANAGED_LABEL="${OND_LABEL_PREFIX}/managed"
OND_LAB_LABEL="${OND_LABEL_PREFIX}/lab"
OND_FIELD_MANAGER="ocp-network-demos"
OND_SYSTEM_NS="${OND_SYSTEM_NS:-lab-system}"

if [ -t 1 ]; then
  C_RED=$'\033[31m'; C_GRN=$'\033[32m'; C_YLW=$'\033[33m'; C_BLU=$'\033[34m'; C_DIM=$'\033[2m'; C_OFF=$'\033[0m'
else
  C_RED=""; C_GRN=""; C_YLW=""; C_BLU=""; C_DIM=""; C_OFF=""
fi

info() { printf '%s==>%s %s\n' "$C_BLU" "$C_OFF" "$*" >&2; }
ok()   { printf '%s ok%s %s\n' "$C_GRN" "$C_OFF" "$*" >&2; }
warn() { printf '%swarn%s %s\n' "$C_YLW" "$C_OFF" "$*" >&2; }
die()  { printf '%serror%s %s\n' "$C_RED" "$C_OFF" "$*" >&2; exit 1; }

require_cmd() {
  local c
  for c in "$@"; do command -v "$c" >/dev/null 2>&1 || die "required command not found: $c (run 'labs doctor')"; done
}

# ---------------------------------------------------------------------------
# Environment profile
#   OND_ENV selects the profile: a name (envs/<name>.env) or a path.
#   Default: envs/local.env if present, otherwise envs/example.env.
# ---------------------------------------------------------------------------
env_file() {
  local e="${OND_ENV:-}"
  if [ -z "$e" ]; then
    if [ -f "$OND_ROOT/envs/local.env" ]; then e="$OND_ROOT/envs/local.env"; else e="$OND_ROOT/envs/example.env"; fi
  elif [ ! -f "$e" ]; then
    e="$OND_ROOT/envs/$e.env"
  fi
  [ -f "$e" ] || die "environment profile not found: $e"
  printf '%s\n' "$e"
}

load_env() {
  local f; f="$(env_file)"
  case "$f" in */example.env) warn "using envs/example.env (documentation values). Copy it to envs/local.env for your cluster.";; esac
  set -a
  # shellcheck disable=SC1090
  . "$f"
  set +a
}

# ---------------------------------------------------------------------------
# Cluster login
#   Uses the current kubeconfig context, the in-cluster ServiceAccount, or
#   OND_API + OND_TOKEN_FILE (scoped lab-runner token) - never stores tokens.
# ---------------------------------------------------------------------------
ensure_login() {
  require_cmd oc
  if [ -n "${OND_API:-}" ] && [ -n "${OND_TOKEN_FILE:-}" ]; then
    [ -r "$OND_TOKEN_FILE" ] || die "OND_TOKEN_FILE not readable: $OND_TOKEN_FILE"
    export KUBECONFIG="${TMPDIR:-/tmp}/ond-kubeconfig.$$"
    trap 'rm -f "$KUBECONFIG"' EXIT
    local tls=""
    [ "${OND_INSECURE_SKIP_TLS_VERIFY:-false}" = "true" ] && tls="--insecure-skip-tls-verify=true"
    oc login --server="$OND_API" --token="$(cat "$OND_TOKEN_FILE")" $tls >/dev/null || die "login to $OND_API failed"
  fi
  oc whoami >/dev/null 2>&1 || die "not logged in to a cluster (oc login, or set OND_API and OND_TOKEN_FILE)"
}

# ---------------------------------------------------------------------------
# Lab discovery - labs are directories under labs/ containing lab.yml.
# Directories starting with '_' (e.g. labs/_template) are ignored.
# ---------------------------------------------------------------------------
lab_ids() {
  local d
  for d in "$OND_ROOT"/labs/*/; do
    d="${d%/}"; d="${d##*/}"
    case "$d" in _*) continue;; esac
    [ -f "$OND_ROOT/labs/$d/lab.yml" ] && printf '%s\n' "$d"
  done
}

lab_dir() {
  local id="${1:-}"
  [ -n "$id" ] || die "missing lab id (see 'labs list')"
  case "$id" in _*|*/*|.*) die "invalid lab id: $id";; esac
  [ -f "$OND_ROOT/labs/$id/lab.yml" ] || die "unknown lab: $id (see 'labs list')"
  printf '%s\n' "$OND_ROOT/labs/$id"
}

# lab_get <id> <yq expression>   e.g. lab_get c21 '.title'
lab_get() { yq -r "$2 // \"\"" "$(lab_dir "$1")/lab.yml"; }
