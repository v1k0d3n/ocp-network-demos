#!/usr/bin/env bash
# Prepare a Linux host running FRR as the labs' fabric router: the parts every
# lab's router script assumes are already there. Install FRR first; see
# docs/fabric-router.md.
#
# usage: router/base.sh check|show|apply|remove|status
#
#   check   read-only preflight: FRR version, running daemons, kernel modules,
#           existing BGP instance, sudo (changes nothing)
#   show    print the commands that apply would run (changes nothing)
#   apply   turn on IPv4/IPv6 forwarding (old values saved for remove) and
#           create the BGP instance (running config only, not saved)
#   remove  restore the forwarding settings; delete the BGP instance only if
#           no lab config is left in it (run each lab's router remove first)
#   status  FRR version and BGP summary
#
# Values come from the environment profile (envs/local.env):
#   CLUSTER_ROUTER_BGP_ASN  required: this router's ASN
#   CLUSTER_BGP_ASN         required: the cluster's ASN (checked, not configured)
#   FABRIC_ROUTER_ID        optional: BGP router-id (an IPv4 address of the host)
#   FABRIC_ROUTER_SSH       optional: user@host to run on over SSH (needs
#                           passwordless sudo there); without it, runs on this
#                           machine with sudo
#
# The BGP instance uses two settings the lab scripts rely on:
#   no bgp ebgp-requires-policy   accept and send eBGP routes without route-maps
#                                 (FRR's default is to drop them: RFC 8212)
#   no bgp default ipv4-unicast    a new neighbor is activated only in the
#                                 address families a lab asks for
set -euo pipefail

OND_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/common.sh
. "$OND_ROOT/lib/common.sh"
load_env
for v in CLUSTER_ROUTER_BGP_ASN CLUSTER_BGP_ASN; do
  [ -n "${!v:-}" ] || die "set $v in $(env_file)"
done
ASN="$CLUSTER_ROUTER_BGP_ASN"
STATE=/var/lib/ond-fabric-router
SYSCTLS="net.ipv4.ip_forward net.ipv6.conf.all.forwarding"

on_router() {  # run a command line as the user on the router
  if [ -n "${FABRIC_ROUTER_SSH:-}" ]; then ssh -o BatchMode=yes -o ConnectTimeout=8 "$FABRIC_ROUTER_SSH" "$1"; else bash -c "$1"; fi
}
run_root() {  # run a shell script (stdin) as root on the router
  if [ -n "${FABRIC_ROUTER_SSH:-}" ]; then ssh -o BatchMode=yes "$FABRIC_ROUTER_SSH" "sudo -n bash -s"; else sudo bash -s; fi
}
run_vtysh() {  # feed vtysh commands (stdin) to FRR; show only errors
  local cmds; cmds="$(cat)"
  printf '%s\n' "$cmds" | { if [ -n "${FABRIC_ROUTER_SSH:-}" ]; then ssh -o BatchMode=yes "$FABRIC_ROUTER_SSH" "sudo -n vtysh"; else sudo vtysh; fi; } \
    | grep -E '^%|[Ee]rror|[Uu]nknown command' >&2 || true
}
vtysh_cmd() { on_router "sudo -n vtysh -c '$1'"; }

host_apply() {
  cat <<EOF
set -e
mkdir -p ${STATE}
if [ ! -f ${STATE}/sysctl.prev ]; then for s in ${SYSCTLS}; do echo "\$s=\$(sysctl -n \$s)"; done > ${STATE}/sysctl.prev; fi
sysctl -qw net.ipv4.ip_forward=1 net.ipv6.conf.all.forwarding=1
EOF
}
vtysh_apply() {
  cat <<EOF
configure terminal
router bgp ${ASN}
EOF
  [ -z "${FABRIC_ROUTER_ID:-}" ] || echo " bgp router-id ${FABRIC_ROUTER_ID}"
  cat <<EOF
 no bgp ebgp-requires-policy
 no bgp default ipv4-unicast
exit
EOF
}

check() {
  local ok=1 v running cfg
  say_ok()  { printf '  ok    %s\n' "$1"; }
  say_bad() { printf '  FIX   %s\n' "$1"; ok=0; }
  say_inf() { printf '  info  %s\n' "$1"; }
  echo "fabric router: ${FABRIC_ROUTER_SSH:-this host}"
  if ! on_router "sudo -n true" 2>/dev/null; then
    say_bad "passwordless sudo is not available (the scripts run vtysh and ip as root)"; return 1
  fi
  say_ok "passwordless sudo"
  v="$(on_router "sudo -n vtysh -c 'show version'" 2>/dev/null | sed -n 's/^FRRouting \([0-9][0-9.]*\).*/\1/p' | head -1)"
  if [ -z "$v" ]; then say_bad "FRR is not installed or not running (systemctl enable --now frr)"; return 1; fi
  if [ "${v%%.*}" -ge 10 ]; then say_ok "FRR $v"; else say_bad "FRR $v: the SRv6 lab (a05) needs 10.x; the others work on 9.x"; fi
  running="$(on_router "pgrep -lx 'zebra|bgpd|isisd|staticd' | awk '{print \$2}' | sort | tr '\n' ' '")"
  for d in zebra bgpd; do
    case " $running " in *" $d "*) say_ok "$d is running" ;; *) say_bad "$d is not running: set ${d}=yes in /etc/frr/daemons, then systemctl restart frr" ;; esac
  done
  case " $running " in *" isisd "*) say_ok "isisd is running (a05)" ;; *) say_inf "isisd is not running: only a05 needs it (set isisd=yes, or a05's script starts it)" ;; esac
  for m in vrf vxlan bridge; do
    if on_router "modinfo -n $m >/dev/null 2>&1 || [ -d /sys/module/$m ]"; then say_ok "kernel module $m"; else say_bad "kernel module $m is missing (VRF-lite, EVPN labs)"; fi
  done
  for s in net.ipv4.ip_forward net.ipv6.conf.all.forwarding; do
    [ "$(on_router "sysctl -n $s")" = 1 ] && say_ok "$s=1" || say_inf "$s=0 (apply turns it on)"
  done
  cfg="$(vtysh_cmd 'show running-config' 2>/dev/null | grep -E '^router bgp [0-9]+$' || true)"
  if [ -z "$cfg" ]; then say_inf "no BGP instance yet (apply creates router bgp $ASN)"
  elif [ "$cfg" = "router bgp $ASN" ]; then say_ok "BGP instance router bgp $ASN exists"
  else say_bad "FRR already runs ${cfg}: set CLUSTER_ROUTER_BGP_ASN to that ASN (FRR allows one default instance)"; fi
  [ "$CLUSTER_BGP_ASN" != "$ASN" ] && say_ok "cluster ASN $CLUSTER_BGP_ASN differs from the router's (eBGP)" \
    || say_bad "CLUSTER_BGP_ASN and CLUSTER_ROUTER_BGP_ASN are the same; the labs use eBGP"
  [ "$ok" = 1 ] && echo "ready: run $0 apply, then the lab's router script" || { echo "fix the items marked FIX"; return 1; }
}

case "${1:-}" in
  check) check ;;
  show)
    echo "# shell (as root on ${FABRIC_ROUTER_SSH:-this host})"; host_apply; echo
    echo "# vtysh"; vtysh_apply ;;
  apply)
    host_apply | run_root
    vtysh_apply | run_vtysh
    echo "applied. check: $0 status" ;;
  remove)
    left="$(vtysh_cmd 'show running-config' | sed -n "/^router bgp ${ASN}\$/,/^exit/p" | grep -cE '^ neighbor ' || true)"
    vrfs="$(vtysh_cmd 'show running-config' | grep -cE "^router bgp ${ASN} vrf " || true)"
    if [ "${left:-0}" -eq 0 ] && [ "${vrfs:-0}" -eq 0 ]; then
      printf 'configure terminal\nno router bgp %s\n' "$ASN" | run_vtysh
      echo "deleted router bgp $ASN"
    else
      echo "router bgp $ASN still has ${left} neighbor line(s) and ${vrfs} VRF instance(s): kept. Run each lab's router remove first." >&2
    fi
    run_root <<EOF
if [ -f ${STATE}/sysctl.prev ]; then while IFS= read -r kv; do sysctl -qw "\$kv"; done < ${STATE}/sysctl.prev; rm -f ${STATE}/sysctl.prev; fi
EOF
    echo "removed" ;;
  status)
    for c in "show version" "show bgp summary"; do echo "### $c"; vtysh_cmd "$c"; done ;;
  *) echo "usage: $0 check|show|apply|remove|status" >&2; exit 2 ;;
esac
