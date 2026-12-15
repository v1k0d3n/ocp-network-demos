#!/usr/bin/env bash
# Configure a Linux host running FRR as the fabric side of a03-evpn-ip-vrf:
# the EVPN peer of the cluster nodes and, for each tenant, an IP-VRF (L3VNI)
# with a routed test subnet behind it (a host in a network namespace).
#
# usage: labs/a03-evpn-ip-vrf/router/evpn-ip-vrf.sh show|apply|remove|status
#
#   show    print the commands that apply would run (changes nothing)
#   apply   create each tenant's VRF, L3VNI bridge and VXLAN device and test
#           host (with a web server on port 8080), and add the EVPN neighbors and tenant BGP VRFs to FRR
#           (running config only, not saved)
#   remove  undo the tenant parts of apply (the shared EVPN neighbors stay)
#   status  EVPN sessions, the L3VNIs, and each tenant's routes
#
# Values come from the same environment profile as the lab (envs/local.env),
# plus two that only this script uses:
#   A03_NODE_ADDRESSES  required: the cluster nodes' underlay addresses, space
#                       separated (the nodes' BGP source addresses)
#   A03_ROUTER_SSH      optional: user@host to run on over SSH (needs
#                       passwordless sudo there); without it, apply/remove/
#                       status run on this machine with sudo
#
# Each tenant's router VRF is named like its network (cyan-net) and uses the
# L3VNI as its table number. The router needs FRR with bgpd and zebra,
# iproute2, python3, systemd, and the vrf, vxlan and bridge kernel modules. Kernel devices are
# not persistent: run apply again after a reboot. If you have a real EVPN
# fabric, configure the same L3VNIs and route targets there instead.
set -euo pipefail

LAB_ID=a03-evpn-ip-vrf
OND_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
# shellcheck source=lib/render.sh
. "$OND_ROOT/lib/render.sh"
load_env
export_lab_defaults "$LAB_ID"
: "${A03_NODE_ADDRESSES:?set A03_NODE_ADDRESSES (the nodes underlay addresses) in $(env_file)}"
: "${A03_ROUTER_ADDRESS:?set A03_ROUTER_ADDRESS in $(env_file)}"
: "${CLUSTER_BGP_ASN:?set CLUSTER_BGP_ASN in $(env_file)}"
: "${CLUSTER_ROUTER_BGP_ASN:?set CLUSTER_ROUTER_BGP_ASN in $(env_file)}"

ASN="$CLUSTER_ROUTER_BGP_ASN"

tenant() {  # tenant A|B: sets NET VNI RT EXT_ROUTER EXT_IP and device names
  local t="$1"
  eval "NET=\$A03_NETWORK_$t VNI=\$A03_VNI_$t RT=\$A03_ROUTE_TARGET_$t EXT_ROUTER=\$A03_EXTERNAL_${t}_ROUTER EXT_IP=\$A03_EXTERNAL_${t}_IP"
  COLOR="${NET%-net}"
  VRF="$NET"                 # router VRF, named like the network
  BR="br-${COLOR}"           # L3VNI bridge, the VRF's SVI
  VX="vx-${COLOR}"           # VXLAN device for the L3VNI
  NETNS="${COLOR}-ext"       # test host on the tenant's external subnet
  VETH="${COLOR}-ext-rt"     # router side of the test host's link, in the VRF
  local dev
  for dev in "$VRF" "$BR" "$VX" "$VETH"; do
    [ "${#dev}" -le 15 ] || die "interface name $dev is longer than 15 characters; use a shorter A03_NETWORK_$t"
  done
}

vtysh_underlay() {  # EVPN neighbors in the default VRF (shared with other EVPN labs)
  local n
  printf "%s" "-c 'configure terminal' -c 'router bgp ${ASN}'"
  for n in $A03_NODE_ADDRESSES; do
    printf " %s" "-c 'neighbor $n remote-as ${CLUSTER_BGP_ASN}'"
  done
  printf " %s" "-c 'address-family l2vpn evpn'"
  for n in $A03_NODE_ADDRESSES; do printf " %s" "-c 'neighbor $n activate'"; done
  printf " %s" "-c 'advertise-all-vni' -c 'exit-address-family'"
}

vtysh_tenant_add() {
  printf "%s" "-c 'configure terminal' -c 'vrf ${VRF}' -c 'vni ${VNI}' -c 'exit-vrf'"
  printf " %s" "-c 'router bgp ${ASN} vrf ${VRF}' -c 'no bgp ebgp-requires-policy'"
  printf " %s" "-c 'address-family ipv4 unicast' -c 'redistribute connected' -c 'exit-address-family'"
  printf " %s" "-c 'address-family l2vpn evpn' -c 'advertise ipv4 unicast' -c 'route-target import ${RT}' -c 'route-target export ${RT}' -c 'exit-address-family'"
}

script_apply() {
  echo "set -e"
  for t in A B; do
    tenant "$t"
    cat <<EOF
# ${NET}: VRF ${VRF} (table ${VNI}) with L3VNI ${VNI} on bridge ${BR}, and a test host ${EXT_IP} on ${EXT_ROUTER}.
ip link show ${VRF} >/dev/null 2>&1 || ip link add ${VRF} type vrf table ${VNI}
ip link set ${VRF} up
ip link show ${BR} >/dev/null 2>&1 || ip link add ${BR} type bridge
ip link set ${BR} master ${VRF} mtu ${A03_MTU} addrgenmode none up
ip link show ${VX} >/dev/null 2>&1 || ip link add ${VX} type vxlan id ${VNI} local ${A03_ROUTER_ADDRESS} dstport 4789 nolearning
ip link set ${VX} mtu ${A03_MTU} master ${BR} up
bridge link set dev ${VX} learning off
ip netns list | grep -qw ${NETNS} || ip netns add ${NETNS}
ip link show ${VETH} >/dev/null 2>&1 || ip link add ${VETH} type veth peer name eth0 netns ${NETNS}
ip link set ${VETH} master ${VRF} mtu ${A03_MTU} up
ip addr replace ${EXT_ROUTER} dev ${VETH}
ip -n ${NETNS} link set lo up
ip -n ${NETNS} link set eth0 mtu ${A03_MTU} up
ip -n ${NETNS} addr replace ${EXT_IP}/${EXT_ROUTER#*/} dev eth0
ip -n ${NETNS} route replace default via ${EXT_ROUTER%/*}
# A small web server on the test host (port 8080), serving only its own page.
mkdir -p /run/a03-${COLOR}-web && echo "${NET} external host" > /run/a03-${COLOR}-web/index.html
systemctl is-active -q a03-${COLOR}-web || systemd-run --unit a03-${COLOR}-web --collect -p NetworkNamespacePath=/run/netns/${NETNS} python3 -m http.server 8080 --directory /run/a03-${COLOR}-web >/dev/null
EOF
  done
  echo "# Control plane: EVPN sessions to the nodes (default VRF), then one BGP VRF per tenant."
  echo "vtysh $(vtysh_underlay)"
  for t in A B; do
    tenant "$t"
    echo "vtysh $(vtysh_tenant_add)"
  done
  echo "echo 'applied: IP-VRFs ${A03_NETWORK_A} (L3VNI ${A03_VNI_A}) and ${A03_NETWORK_B} (L3VNI ${A03_VNI_B})'"
}

script_remove() {
  for t in A B; do
    tenant "$t"
    cat <<EOF
systemctl stop a03-${COLOR}-web 2>/dev/null || true
rm -rf /run/a03-${COLOR}-web
vtysh -c 'configure terminal' -c 'no router bgp ${ASN} vrf ${VRF}' || true
vtysh -c 'configure terminal' -c 'vrf ${VRF}' -c 'no vni ${VNI}' -c 'exit-vrf' || true
ip netns del ${NETNS} 2>/dev/null || true
ip link del ${VETH} 2>/dev/null || true
ip link del ${VX} 2>/dev/null || true
ip link del ${BR} 2>/dev/null || true
ip link del ${VRF} 2>/dev/null || true
EOF
  done
  echo "echo 'removed. The EVPN neighbors in the default VRF were left in place (other EVPN networks may use them).'"
}

script_status() {
  cat <<EOF
vtysh -c 'show bgp l2vpn evpn summary'
vtysh -c 'show evpn vni'
echo; echo "EVPN type-5 (IP prefix) routes:"
vtysh -c 'show bgp l2vpn evpn route type prefix'
EOF
  for t in A B; do
    tenant "$t"
    echo "echo; echo '${VRF} routes:'; vtysh -c 'show ip route vrf ${VRF}'"
  done
}

run() {  # run <script text>
  if [ -n "${A03_ROUTER_SSH:-}" ]; then
    ssh -o BatchMode=yes "$A03_ROUTER_SSH" 'sudo -n bash -s' <<<"$1"
  else
    sudo bash -s <<<"$1"
  fi
}

case "${1:-}" in
  show)   script_apply ;;
  apply)  run "$(script_apply)" ;;
  remove) run "$(script_remove)" ;;
  status) run "$(script_status)" ;;
  *) sed -n '2,27p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
