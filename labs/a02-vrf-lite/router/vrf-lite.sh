#!/usr/bin/env bash
# Configure a Linux host running FRR as the upstream router of a02-vrf-lite:
# per tenant, a VRF, a VLAN interface in it facing the node, and a BGP instance
# in that VRF with the node as its neighbor. Run router/base.sh apply first
# (see docs/fabric-router.md). Skip this if your upstream router is something
# else (a firewall, a ToR): give it the same VRFs, VLANs and sessions there.
#
# usage: labs/a02-vrf-lite/router/vrf-lite.sh show|apply|remove|status
#
#   show    print the commands that apply would run (changes nothing)
#   apply   create what is missing (kernel devices and FRR running config
#           only, nothing saved). Anything that already exists is left as it
#           is, and remembered as not ours, so remove leaves it in place.
#   remove  undo apply: delete only what apply created
#   status  each VRF's interface, BGP session and routes
#
# Values come from the same environment profile as the lab (envs/local.env):
# A02_NETWORK_*, A02_VLAN_*, A02_ROUTER_LINK_*, A02_NODE_LINK_*,
# A02_LINK_PREFIX, A02_LINK_MTU, CLUSTER_BGP_ASN and CLUSTER_ROUTER_BGP_ASN
# (this router's ASN). More are used only here:
#   A02_ROUTER_PARENT       required: the router's NIC that trunks both VLANs
#   A02_ROUTER_TABLE_A/_B   kernel table IDs for the two VRFs (default 1201/1202)
#   A02_ROUTER_VIA_DEFAULT  "yes" to connect each VRF to the router's default
#                           VRF both ways: the VRF learns the default VRF's
#                           routes (for example a default route to a firewall)
#                           and the default VRF learns the tenant's subnet.
#                           Then traffic between tenants leaves through the
#                           default VRF's upstream, where a firewall can allow
#                           one direction only. Without it the VRFs stay apart.
#   A02_ROUTER_SSH          optional: user@host to run on (passwordless sudo);
#                           without it, runs on this machine with sudo
set -euo pipefail

LAB_ID=a02-vrf-lite
OND_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
# shellcheck source=lib/render.sh
. "$OND_ROOT/lib/render.sh"
load_env
export_lab_defaults "$LAB_ID"
: "${A02_ROUTER_TABLE_A:=1201}" "${A02_ROUTER_TABLE_B:=1202}" "${A02_ROUTER_VIA_DEFAULT:=no}"
for v in A02_ROUTER_PARENT CLUSTER_BGP_ASN CLUSTER_ROUTER_BGP_ASN A02_NETWORK_A A02_NETWORK_B \
         A02_VLAN_A A02_VLAN_B A02_ROUTER_LINK_A A02_ROUTER_LINK_B A02_NODE_LINK_A A02_NODE_LINK_B; do
  [ -n "${!v:-}" ] || die "set $v in $(env_file)"
done
ASN="$CLUSTER_ROUTER_BGP_ASN"
STATE=/var/lib/ond-fabric-router/a02

on_router() {
  if [ -n "${A02_ROUTER_SSH:-}" ]; then ssh -o BatchMode=yes -o ConnectTimeout=8 "$A02_ROUTER_SSH" "$1"; else bash -c "$1"; fi
}
run_vtysh() {
  local cmds; cmds="$(cat)"
  printf '%s\n' "$cmds" | { if [ -n "${A02_ROUTER_SSH:-}" ]; then ssh -o BatchMode=yes "$A02_ROUTER_SSH" "sudo -n vtysh"; else sudo vtysh; fi; } \
    | grep -E '^%|[Ee]rror|[Uu]nknown command' >&2 || true
}
vtysh_cmd() { on_router "sudo -n vtysh -c '$1'"; }
tenant() { # <A|B>: sets VRF VLAN DEV RL NL TABLE for that tenant
  local n="A02_NETWORK_$1" v="A02_VLAN_$1" r="A02_ROUTER_LINK_$1" l="A02_NODE_LINK_$1" t="A02_ROUTER_TABLE_$1"
  VRF="${!n}"; VLAN="${!v}"; DEV="$A02_ROUTER_PARENT.$VLAN"; RL="${!r}"; NL="${!l}"; TABLE="${!t}"
}
ip_cmds() { # the kernel side for one tenant
  echo "ip link add $VRF type vrf table $TABLE && ip link set $VRF up"
  echo "ip link add link $A02_ROUTER_PARENT name $DEV type vlan id $VLAN && ip link set $DEV mtu ${A02_LINK_MTU} && ip addr add $RL/${A02_LINK_PREFIX} dev $DEV && ip link set $DEV master $VRF && ip link set $DEV up"
}
bgp_cmds() { # the FRR side for one tenant
  echo "configure terminal"
  echo "router bgp $ASN vrf $VRF"
  echo " no bgp ebgp-requires-policy"
  echo " no bgp default ipv4-unicast"
  echo " neighbor $NL remote-as $CLUSTER_BGP_ASN"
  echo " neighbor $NL description $LAB_ID node"
  echo " address-family ipv4 unicast"
  echo "  neighbor $NL activate"
  if [ "$A02_ROUTER_VIA_DEFAULT" = yes ]; then echo "  import vrf default"; fi
  echo " exit-address-family"
  echo "exit"
  if [ "$A02_ROUTER_VIA_DEFAULT" = yes ]; then
    echo "router bgp $ASN"
    echo " address-family ipv4 unicast"
    echo "  import vrf $VRF"
    echo " exit-address-family"
    echo "exit"
  fi
}

case "${1:-}" in
  show)
    for T in A B; do
      tenant "$T"
      echo "# tenant $T on ${A02_ROUTER_SSH:-this host}: shell (as root), skipped for devices that already exist"
      ip_cmds
      echo "# vtysh, skipped if 'router bgp $ASN vrf $VRF' already exists"
      bgp_cmds
    done ;;
  apply)
    running="$(vtysh_cmd 'show running-config')"
    on_router "sudo -n mkdir -p $STATE && sudo -n touch $STATE/created"
    for T in A B; do
      tenant "$T"
      if on_router "ip link show $VRF >/dev/null 2>&1"; then
        echo "vrf $VRF exists: left as is"
      else
        on_router "sudo -n bash -c '$(ip_cmds | head -1)'"
        on_router "echo vrf $VRF | sudo -n tee -a $STATE/created >/dev/null"; echo "created vrf $VRF (table $TABLE)"
      fi
      if on_router "ip link show $DEV >/dev/null 2>&1"; then
        echo "$DEV exists: left as is ($(on_router "ip -br addr show $DEV" | awk '{print $3}'), in $(on_router "basename \$(readlink /sys/class/net/$DEV/master) 2>/dev/null || echo no vrf"))"
      else
        on_router "sudo -n bash -c '$(ip_cmds | tail -1)'"
        on_router "echo dev $DEV | sudo -n tee -a $STATE/created >/dev/null"; echo "created $DEV ($RL/${A02_LINK_PREFIX}) in $VRF"
      fi
      if printf '%s\n' "$running" | grep -q "^router bgp $ASN vrf $VRF\$"; then
        echo "router bgp $ASN vrf $VRF exists: left as is"
      else
        bgp_cmds | run_vtysh
        on_router "echo bgp $VRF | sudo -n tee -a $STATE/created >/dev/null"; echo "created router bgp $ASN vrf $VRF (neighbor $NL)"
      fi
    done
    echo "applied. check: $0 status" ;;
  remove)
    created="$(on_router "cat $STATE/created 2>/dev/null" || true)"
    for T in B A; do
      tenant "$T"
      if printf '%s\n' "$created" | grep -qx "bgp $VRF"; then
        { echo "configure terminal"; echo "no router bgp $ASN vrf $VRF"
          if [ "$A02_ROUTER_VIA_DEFAULT" = yes ]; then
            printf 'router bgp %s\n address-family ipv4 unicast\n  no import vrf %s\n exit-address-family\nexit\n' "$ASN" "$VRF"
          fi
        } | run_vtysh
        echo "removed router bgp $ASN vrf $VRF"
      fi
      if printf '%s\n' "$created" | grep -qx "dev $DEV"; then on_router "sudo -n ip link del $DEV"; echo "removed $DEV"; fi
      if printf '%s\n' "$created" | grep -qx "vrf $VRF"; then on_router "sudo -n ip link del $VRF"; echo "removed vrf $VRF"; fi
    done
    on_router "sudo -n rm -rf $STATE"
    echo "removed (anything that existed before apply was left in place)" ;;
  status)
    for T in A B; do
      tenant "$T"
      echo "### $VRF: $(on_router "ip -br addr show $DEV 2>/dev/null || echo \"$DEV missing\"")"
      vtysh_cmd "show bgp vrf $VRF ipv4 unicast summary" | grep -E "Neighbor|^$NL " || echo "no session to $NL in $VRF"
      vtysh_cmd "show ip route vrf $VRF" | grep -E '^[A-Z][>* ]' || true
    done ;;
  *) echo "usage: $0 show|apply|remove|status" >&2; exit 2 ;;
esac
