#!/usr/bin/env bash
# Configure a Linux host running FRR as the fabric side of a04-evpn-mac-vrf:
# the EVPN peer of the cluster nodes, the VTEP for the purple network's VNI,
# and a test host on that segment (in a network namespace).
#
# usage: labs/a04-evpn-mac-vrf/router/evpn-peer.sh show|apply|remove|status
#
#   show    print the commands that apply would run (changes nothing)
#   apply   create the bridge, VXLAN device and test host, and add the BGP
#           neighbors and the VNI to FRR (running config only, not saved)
#   remove  undo apply
#   status  BGP EVPN sessions, the VNI, and the MACs learned on it
#
# Values come from the same environment profile as the lab (envs/local.env),
# plus two that only this script uses:
#   A04_NODE_ADDRESSES  required: the cluster nodes' underlay addresses, space
#                       separated (the nodes' BGP source addresses)
#   A04_ROUTER_SSH      optional: user@host to run on over SSH (needs
#                       passwordless sudo there); without it, apply/remove/
#                       status run on this machine with sudo
#
# The router needs FRR with bgpd and zebra, iproute2, and the vxlan and bridge
# kernel modules. Kernel devices are not persistent: run apply again after a
# reboot. If you have a real EVPN fabric instead, configure the same VNI and
# route target there and skip this script.
set -euo pipefail

LAB_ID=a04-evpn-mac-vrf
OND_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
# shellcheck source=lib/render.sh
. "$OND_ROOT/lib/render.sh"
load_env
export_lab_defaults "$LAB_ID"
: "${A04_NODE_ADDRESSES:?set A04_NODE_ADDRESSES (the nodes underlay addresses) in $(env_file)}"
: "${CLUSTER_BGP_ASN:?set CLUSTER_BGP_ASN in $(env_file)}"
: "${CLUSTER_ROUTER_BGP_ASN:?set CLUSTER_ROUTER_BGP_ASN in $(env_file)}"

# Device names follow the network name: purple-net -> br-purple, vx-purple,
# netns purple-ext (Linux interface names are limited to 15 characters).
COLOR="${A04_NETWORK%-net}"
BR="br-${COLOR}"          # bridge for the VNI
VX="vx-${COLOR}"          # VXLAN device for the VNI
NETNS="${COLOR}-ext"      # test host
VETH="${COLOR}-ext-br"    # test host's link into the bridge
for dev in "$BR" "$VX" "$VETH"; do
  [ "${#dev}" -le 15 ] || die "interface name $dev is longer than 15 characters; use a shorter A04_NETWORK"
done
PREFIX="${A04_SUBNET#*/}"

vtysh_args() {  # vtysh_args add|remove
  local n no=""
  [ "$1" = remove ] && no="no "
  printf "%s" "-c 'configure terminal' -c 'router bgp ${CLUSTER_ROUTER_BGP_ASN}'"
  if [ "$1" = add ]; then
    for n in $A04_NODE_ADDRESSES; do
      printf " %s" "-c 'neighbor $n remote-as ${CLUSTER_BGP_ASN}' -c 'neighbor $n description ${A04_NETWORK}-evpn'"
    done
    printf " %s" "-c 'address-family l2vpn evpn'"
    for n in $A04_NODE_ADDRESSES; do printf " %s" "-c 'neighbor $n activate'"; done
    printf " %s" "-c 'advertise-all-vni' -c 'vni ${A04_VNI}' -c 'route-target import ${A04_ROUTE_TARGET}' -c 'route-target export ${A04_ROUTE_TARGET}' -c 'exit-vni' -c 'exit-address-family'"
  else
    printf " %s" "-c 'address-family l2vpn evpn' -c '${no}vni ${A04_VNI}' -c 'exit-address-family'"
    for n in $A04_NODE_ADDRESSES; do printf " %s" "-c '${no}neighbor $n remote-as ${CLUSTER_BGP_ASN}'"; done
  fi
}

script_apply() {
  cat <<EOF
set -e
# Layer 2: a bridge for VNI ${A04_VNI}, with a VXLAN port sourced from the router's VTEP address.
ip link show ${BR} >/dev/null 2>&1 || ip link add ${BR} type bridge
ip link set ${BR} mtu ${A04_MTU} addrgenmode none up
ip link show ${VX} >/dev/null 2>&1 || ip link add ${VX} type vxlan id ${A04_VNI} local ${A04_ROUTER_ADDRESS} dstport 4789 nolearning
ip link set ${VX} mtu ${A04_MTU} master ${BR} up
bridge link set dev ${VX} learning off
# The test host: a network namespace on the bridge, playing a server that has not moved yet.
ip netns list | grep -qw ${NETNS} || ip netns add ${NETNS}
ip link show ${VETH} >/dev/null 2>&1 || ip link add ${VETH} type veth peer name eth0 netns ${NETNS}
ip link set ${VETH} mtu ${A04_MTU} master ${BR} up
ip -n ${NETNS} link set lo up
ip -n ${NETNS} link set eth0 address ${A04_EXTERNAL_MAC} mtu ${A04_MTU} up
ip -n ${NETNS} addr replace ${A04_EXTERNAL_IP}/${PREFIX} dev eth0
# Control plane: EVPN-only sessions to the nodes, and the VNI with the lab's route target.
vtysh $(vtysh_args add)
echo "applied: VNI ${A04_VNI} on ${BR}, test host ${A04_EXTERNAL_IP} in netns ${NETNS}"
EOF
}

script_remove() {
  cat <<EOF
vtysh $(vtysh_args remove) || true
ip netns del ${NETNS} 2>/dev/null || true
ip link del ${VETH} 2>/dev/null || true
ip link del ${VX} 2>/dev/null || true
ip link del ${BR} 2>/dev/null || true
echo "removed. advertise-all-vni was left in place under l2vpn evpn; remove it by hand if nothing else uses EVPN."
EOF
}

script_status() {
  cat <<EOF
vtysh -c 'show bgp l2vpn evpn summary'
vtysh -c 'show evpn vni ${A04_VNI}'
echo; echo "MACs on VNI ${A04_VNI} (remote = learned over EVPN from the cluster):"
vtysh -c 'show evpn mac vni ${A04_VNI}'
echo; ip -n ${NETNS} -br addr show eth0
EOF
}

run() {  # run <script text>
  if [ -n "${A04_ROUTER_SSH:-}" ]; then
    ssh -o BatchMode=yes "$A04_ROUTER_SSH" 'sudo -n bash -s' <<<"$1"
  else
    sudo bash -s <<<"$1"
  fi
}

case "${1:-}" in
  show)   script_apply ;;
  apply)  run "$(script_apply)" ;;
  remove) run "$(script_remove)" ;;
  status) run "$(script_status)" ;;
  *) sed -n '2,25p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
