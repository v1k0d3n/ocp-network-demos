#!/usr/bin/env bash
# Assertion helpers for labs/<id>/verify.sh.
# shellcheck source=lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

OND_PASS=0
OND_FAIL=0

pass() { OND_PASS=$((OND_PASS + 1)); printf '  %sPASS%s %s\n' "$C_GRN" "$C_OFF" "$*"; }
fail() { OND_FAIL=$((OND_FAIL + 1)); printf '  %sFAIL%s %s\n' "$C_RED" "$C_OFF" "$*"; }

# expect_success "<description>" <command...>
expect_success() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then pass "$d"; else fail "$d"; fi; }
# expect_failure "<description>" <command...>
expect_failure() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then fail "$d"; else pass "$d"; fi; }

# primary_udn_ip <namespace> <pod>: IPv4 of the pod's primary UDN interface (ovn-udn1)
primary_udn_ip() {
  oc get pod "$2" -n "$1" -o jsonpath='{.metadata.annotations.k8s\.v1\.cni\.cncf\.io/network-status}' \
    | yq -p json -r '.[] | select(.interface == "ovn-udn1") | .ips[0]'
}

# http_get <namespace> <pod> <url>: exits non-zero if the request fails or times out
http_get() { oc exec -n "$1" "$2" -- curl -s -o /dev/null --max-time 5 --fail "$3"; }

# icmp_ping <namespace> <pod> <ip>: one ICMP echo from inside the pod, without
# a ping binary or extra privileges (uses an unprivileged ICMP socket, which
# OpenShift allows through net.ipv4.ping_group_range). Retries 3 times.
icmp_ping() {
  oc exec -n "$1" "$2" -- python3 -c '
import socket, struct, sys
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_ICMP)
s.settimeout(2)
for seq in range(3):
    s.sendto(struct.pack("!BBHHH", 8, 0, 0, 0, seq) + b"ocp-network-demos", (sys.argv[1], 0))
    try:
        s.recvfrom(1024)
        sys.exit(0)
    except socket.timeout:
        pass
sys.exit(1)
' "$3"
}

# wait_for <seconds> <command...>: retry a command every 5s until it succeeds
wait_for() {
  local deadline=$(( $(date +%s) + $1 )); shift
  until "$@" >/dev/null 2>&1; do
    [ "$(date +%s)" -lt "$deadline" ] || return 1
    sleep 5
  done
}

# secondary_ip <namespace> <pod> <interface>: first IP on a named secondary interface
secondary_ip() {
  oc get pod "$2" -n "$1" -o json \
    | yq -p json -r '.metadata.annotations["k8s.v1.cni.cncf.io/network-status"] | from_yaml | .[] | select(.interface == "'"$3"'") | .ips[0]'
}

verify_summary() {
  printf '\n%s passed, %s failed\n' "$OND_PASS" "$OND_FAIL"
  [ "$OND_FAIL" -eq 0 ]
}

# http_body <namespace> <pod> <url>: response body (empty on failure)
http_body() { oc exec -n "$1" "$2" -- curl -s --max-time 5 "$3" 2>/dev/null || true; }

# cluster_ip <namespace> <service>
cluster_ip() { oc get service "$2" -n "$1" -o jsonpath='{.spec.clusterIP}'; }
