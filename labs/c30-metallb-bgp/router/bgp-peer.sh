#!/usr/bin/env bash
# Configure a Linux host running FRR as the upstream router of c30-metallb-bgp:
# an eBGP neighbor for each cluster node in the default VRF that accepts the
# network's prefix and the VIPs. Run router/base.sh apply first (see
# docs/fabric-router.md). Skip this if your upstream router is something else
# (a firewall, a ToR): peer it with the nodes and allow C30_SUBNET and
# C30_VIP_POOL there.
#
# usage: labs/c30-metallb-bgp/router/bgp-peer.sh show|apply|remove|status
#
#   show    print the commands that apply would run (changes nothing)
#   apply   add the nodes as BGP neighbors and activate them for IPv4
#           (running config only, not saved)
#   remove  undo apply: delete neighbors this script created; for neighbors
#           that already existed (another lab's), only deactivate IPv4
#   status  the sessions, the routes learned for the network and the VIPs, and
#           an HTTP test of the VIP from the router
#
# Values come from the same environment profile as the lab (envs/local.env).
# C30_ROUTER_ADDRESS must be this router's address, and C30_ROUTER_ASN its ASN
# (the same as CLUSTER_ROUTER_BGP_ASN when one FRR host serves every lab).
# Two more are used only here:
#   C30_NODE_ADDRESSES  required: the cluster nodes' addresses on the router's
#                       subnet, space separated
#   C30_ROUTER_SSH      optional: user@host to run on (passwordless sudo);
#                       without it, runs on this machine with sudo
set -euo pipefail

LAB_ID=c30-metallb-bgp
OND_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
# shellcheck source=lib/render.sh
. "$OND_ROOT/lib/render.sh"
load_env
export_lab_defaults "$LAB_ID"
for v in C30_NODE_ADDRESSES C30_ROUTER_ASN CLUSTER_BGP_ASN C30_NETWORK C30_SUBNET C30_VIP_POOL C30_VIP; do
  [ -n "${!v:-}" ] || die "set $v in $(env_file)"
done
ASN="$C30_ROUTER_ASN"
STATE=/var/lib/ond-fabric-router/c30

on_router() {
  if [ -n "${C30_ROUTER_SSH:-}" ]; then ssh -o BatchMode=yes -o ConnectTimeout=8 "$C30_ROUTER_SSH" "$1"; else bash -c "$1"; fi
}
run_vtysh() {
  local cmds; cmds="$(cat)"
  printf '%s\n' "$cmds" | { if [ -n "${C30_ROUTER_SSH:-}" ]; then ssh -o BatchMode=yes "$C30_ROUTER_SSH" "sudo -n vtysh"; else sudo vtysh; fi; } \
    | grep -E '^%|[Ee]rror|[Uu]nknown command' >&2 || true
}
vtysh_cmd() { on_router "sudo -n vtysh -c '$1'"; }

vtysh_apply() {
  local n
  echo "configure terminal"
  echo "router bgp ${ASN}"
  for n in $C30_NODE_ADDRESSES; do
    echo " neighbor $n remote-as ${CLUSTER_BGP_ASN}"
  done
  echo " address-family ipv4 unicast"
  for n in $C30_NODE_ADDRESSES; do echo "  neighbor $n activate"; done
  echo " exit-address-family"
  echo "exit"
}

case "${1:-}" in
  show)
    echo "# vtysh on ${C30_ROUTER_SSH:-this host}"; vtysh_apply ;;
  apply)
    # Remember which neighbors are new, so remove leaves other labs' neighbors in place.
    existing="$(vtysh_cmd 'show running-config' | sed -n "/^router bgp ${ASN}\$/,/^exit/p")"
    created=""
    for n in $C30_NODE_ADDRESSES; do
      printf '%s\n' "$existing" | grep -q "^ neighbor $n remote-as" || created="$created $n"
    done
    on_router "sudo -n mkdir -p $STATE && echo '${created# }' | sudo -n tee -a $STATE/created >/dev/null"
    vtysh_apply | run_vtysh
    echo "applied${created:+ (new neighbors:$created)}. check: $0 status" ;;
  remove)
    created="$(on_router "cat $STATE/created 2>/dev/null" || true)"
    {
      echo "configure terminal"; echo "router bgp ${ASN}"
      echo " address-family ipv4 unicast"
      for n in $C30_NODE_ADDRESSES; do echo "  no neighbor $n activate"; done
      echo " exit-address-family"
      for n in $created; do echo " no neighbor $n"; done
      echo "exit"
    } | run_vtysh
    on_router "sudo -n rm -rf $STATE"
    echo "removed" ;;
  status)
    for c in "show bgp ipv4 unicast summary" "show bgp ipv4 unicast ${C30_SUBNET} longer-prefixes" "show bgp ipv4 unicast ${C30_VIP_POOL} longer-prefixes"; do
      echo "### $c"; vtysh_cmd "$c"
    done
    echo "### http://${C30_VIP}/ from the router (Service port 80)"
    on_router "curl -s -m 5 http://${C30_VIP}/ || echo 'no answer'" ;;
  *) echo "usage: $0 show|apply|remove|status" >&2; exit 2 ;;
esac
