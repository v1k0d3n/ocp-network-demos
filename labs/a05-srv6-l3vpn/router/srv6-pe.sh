#!/usr/bin/env bash
# Configure a Linux host running FRR as the SRv6 fabric router of
# a05-srv6-l3vpn: IS-IS and an SRv6 uSID locator on the underlay VLAN, a BGP
# VPNv4 session with the PE on each node (OpenPERouter), and the L3VPN's VRF
# with a routed test subnet behind it (a host in a network namespace).
#
# usage: labs/a05-srv6-l3vpn/router/srv6-pe.sh show|apply|remove|status
#
#   show    print the commands that apply would run (changes nothing)
#   apply   create the underlay VLAN, loopback address, VRF and test host
#           (web server on port 8080); start isisd if it is not running; add
#           IS-IS, the SRv6 locator, the VPN peer group and the VRF to FRR
#           (running config only, never saved); set the SRv6 sysctls. The
#           previous sysctl values are recorded for remove.
#   remove  undo everything apply did, and restore the recorded sysctls
#   status  IS-IS adjacency, SRv6 locators and SIDs, VPN routes, VRF routes
#
# Optional, with A05_LAN_GATEWAY and A05_LAN_GATEWAY_DEV set: route the VPN to
# and from the rest of the network through that gateway (a firewall). The VRF
# gets a default route via the gateway (exported into the VPN), and the
# network's subnet (A05_SUBNET) is routed from the default VRF into the VRF and
# announced to the default VRF's BGP neighbors. Both directions cross the
# gateway, so a stateful firewall sees whole flows.
#
# Values come from the same environment profile as the lab (envs/local.env),
# plus these, used only here:
#   A05_ROUTER_SSH             optional: user@host to run on (passwordless sudo)
#   A05_ROUTER_UNDERLAY_PARENT required: router NIC that carries A05_UNDERLAY_VLAN
#   A05_ROUTER_LOCATOR         required: the router's uSID locator, same /32
#                              block as A05_LOCATOR (e.g. block:0100::/48)
#   A05_ROUTER_ISIS_NET        required: the router's IS-IS NET (level 1)
#   A05_ROUTER_VRF_TABLE       required: kernel table of the VRF (unique)
#   A05_EXTERNAL_ROUTER        required: router address on the test subnet (CIDR)
#   A05_EXTERNAL_IP            required: test host address on that subnet
#   A05_LAN_GATEWAY / A05_LAN_GATEWAY_DEV   optional: a LAN gateway (and the router device toward it) for the VRF default route
#
# The router runs FRR 10.x with bgpd, isisd and zebra (isisd is started here
# if the frr service did not start it), iproute2, python3 and systemd. Nothing
# is persistent: run apply again after a reboot or an FRR restart.
set -euo pipefail

LAB_ID=a05-srv6-l3vpn
OND_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
# shellcheck source=lib/render.sh
. "$OND_ROOT/lib/render.sh"
load_env
export_lab_defaults "$LAB_ID"
for v in A05_ROUTER_UNDERLAY_PARENT A05_ROUTER_LOCATOR A05_ROUTER_ISIS_NET A05_ROUTER_VRF_TABLE \
         A05_EXTERNAL_ROUTER A05_EXTERNAL_IP A05_UNDERLAY_VLAN A05_FABRIC_LOOPBACK A05_TEP_CIDR \
         CLUSTER_ROUTER_BGP_ASN A05_PE_ASN A05_RD A05_VPN A05_SUBNET; do
  [ -n "${!v:-}" ] || die "set $v in $(env_file)"
done

ASN="$CLUSTER_ROUTER_BGP_ASN"
UIF="${A05_ROUTER_UNDERLAY_PARENT}.${A05_UNDERLAY_VLAN}"
VRF="$A05_VPN"
DEFAULT_V4="0.0.0.0/0"   # public-safety:allow (the IPv4 default route, not an address)
COLOR="$A05_VPN"
NETNS="${COLOR}-ext"
VETH="${COLOR}-ext-rt"
WEB_UNIT="a05-${COLOR}-web"
STATE=/var/lib/a05-srv6
LEAK=""
[ -n "${A05_LAN_GATEWAY:-}" ] && [ -n "${A05_LAN_GATEWAY_DEV:-}" ] && LEAK=yes
for dev in "$UIF" "$VRF" "$VETH"; do
  [ "${#dev}" -le 15 ] || die "interface name $dev is longer than 15 characters"
done
SYSCTLS="net.ipv6.conf.all.forwarding net.ipv6.conf.all.seg6_enabled net.vrf.strict_mode"

vtysh_apply() {
  cat <<EOF
configure terminal
segment-routing
 srv6
  locators
   locator a05
    prefix ${A05_ROUTER_LOCATOR} block-len 32 node-len 16
    behavior usid
   exit
  exit
 exit
exit
interface lo
 ipv6 router isis a05
 isis passive
exit
interface ${UIF}
 ipv6 router isis a05
exit
router isis a05
 is-type level-1
 net ${A05_ROUTER_ISIS_NET}
 segment-routing srv6
  locator a05
 exit
exit
router bgp ${ASN}
 neighbor a05-pe peer-group
 neighbor a05-pe remote-as ${A05_PE_ASN}
 neighbor a05-pe ebgp-multihop 255
 neighbor a05-pe update-source ${A05_FABRIC_LOOPBACK}
 neighbor a05-pe capability extended-nexthop
 neighbor a05-pe description a05-srv6-l3vpn PE (OpenPERouter)
 bgp listen range ${A05_TEP_CIDR} peer-group a05-pe
 address-family ipv4 unicast
  no neighbor a05-pe activate
 exit-address-family
 address-family ipv4 vpn
  neighbor a05-pe activate
 exit-address-family
exit
vrf ${VRF}
exit-vrf
router bgp ${ASN} vrf ${VRF}
 no bgp ebgp-requires-policy
 ! the locator goes on the VRF instance, not the default one: a locator on
 ! the default instance makes FRR invalidate existing vrf-to-vrf leaks that
 ! have no SRv6 SID (for example VRF-lite "import vrf")
 segment-routing srv6
  locator a05
 exit
 address-family ipv4 unicast
  redistribute connected
  sid vpn export auto
  rd vpn export ${ASN}:${A05_RD}
  rt vpn import ${A05_PE_ASN}:${A05_RD}
  rt vpn export ${ASN}:${A05_RD}
  export vpn
  import vpn
 exit-address-family
exit
EOF
  if [ -n "$LEAK" ]; then
    cat <<EOF
router bgp ${ASN} vrf ${VRF}
 address-family ipv4 unicast
  redistribute kernel route-map a05-default-only
 exit-address-family
exit
ip prefix-list a05-default seq 5 permit ${DEFAULT_V4}
route-map a05-default-only permit 10
 match ip address prefix-list a05-default
exit
router bgp ${ASN}
 address-family ipv4 unicast
  network ${A05_SUBNET}
 exit-address-family
exit
EOF
  fi
}

vtysh_remove() {
  cat <<EOF
configure terminal
no router bgp ${ASN} vrf ${VRF}
router bgp ${ASN}
 address-family ipv4 unicast
  no network ${A05_SUBNET}
 exit-address-family
 address-family ipv4 vpn
  no neighbor a05-pe activate
 exit-address-family
 no bgp listen range ${A05_TEP_CIDR} peer-group a05-pe
 no neighbor a05-pe peer-group
exit
no route-map a05-default-only
no ip prefix-list a05-default
no router isis a05
interface ${UIF}
 no ipv6 router isis a05
exit
interface lo
 no ipv6 router isis a05
 no isis passive
exit
segment-routing
 srv6
  locators
   no locator a05
  exit
 exit
exit
EOF
}

host_apply() {
  local gw_ip="${A05_EXTERNAL_ROUTER%/*}" plen="${A05_EXTERNAL_ROUTER#*/}"
  cat <<EOF
set -e
mkdir -p ${STATE}
if [ ! -f ${STATE}/sysctl.prev ]; then for s in ${SYSCTLS}; do echo "\$s=\$(sysctl -n \$s)"; done > ${STATE}/sysctl.prev; fi
sysctl -qw net.vrf.strict_mode=1 net.ipv6.conf.all.forwarding=1 net.ipv6.conf.all.seg6_enabled=1
ip link show ${UIF} >/dev/null 2>&1 || ip link add link ${A05_ROUTER_UNDERLAY_PARENT} name ${UIF} type vlan id ${A05_UNDERLAY_VLAN}
ip link set ${UIF} mtu \$(cat /sys/class/net/${A05_ROUTER_UNDERLAY_PARENT}/mtu) up
sysctl -qw net.ipv6.conf.${UIF//./\/}.seg6_enabled=1
ip -6 addr replace ${A05_FABRIC_LOOPBACK}/128 dev lo
ip link show ${VRF} >/dev/null 2>&1 || ip link add ${VRF} type vrf table ${A05_ROUTER_VRF_TABLE}
ip link set ${VRF} up
sysctl -qw net.ipv4.conf.${VRF}.rp_filter=0   # decapsulated packets enter through the VRF device
ip netns list | grep -qw ${NETNS} || ip netns add ${NETNS}
ip link show ${VETH} >/dev/null 2>&1 || ip link add ${VETH} type veth peer name eth0 netns ${NETNS}
ip link set ${VETH} master ${VRF} up
ip addr replace ${A05_EXTERNAL_ROUTER} dev ${VETH}
ip -n ${NETNS} link set lo up
ip -n ${NETNS} link set eth0 up
ip -n ${NETNS} addr replace ${A05_EXTERNAL_IP}/${plen} dev eth0
ip -n ${NETNS} route replace default via ${gw_ip}
mkdir -p /run/${WEB_UNIT} && echo "a05-${COLOR}-ext" > /run/${WEB_UNIT}/index.html
systemctl is-active --quiet ${WEB_UNIT} || systemd-run --unit ${WEB_UNIT} --collect -p NetworkNamespacePath=/run/netns/${NETNS} python3 -m http.server 8080 --directory /run/${WEB_UNIT} >/dev/null
if ! pgrep -x isisd >/dev/null; then /usr/libexec/frr/isisd -d -F traditional -A 127.0.0.1 </dev/null >/dev/null 2>&1 && touch ${STATE}/isisd.started; sleep 2; fi
EOF
  if [ -n "$LEAK" ]; then
    cat <<EOF
ip route replace table ${A05_ROUTER_VRF_TABLE} default via ${A05_LAN_GATEWAY} dev ${A05_LAN_GATEWAY_DEV}
ip route replace ${A05_SUBNET} dev ${VRF}
EOF
  fi
}

host_remove() {
  cat <<EOF
ip route del ${A05_SUBNET} dev ${VRF} 2>/dev/null || true
ip route del table ${A05_ROUTER_VRF_TABLE} default 2>/dev/null || true
systemctl stop ${WEB_UNIT} 2>/dev/null || true
rm -rf /run/${WEB_UNIT}
ip link del ${VETH} 2>/dev/null || true
ip netns del ${NETNS} 2>/dev/null || true
ip link del ${VRF} 2>/dev/null || true
ip -6 addr del ${A05_FABRIC_LOOPBACK}/128 dev lo 2>/dev/null || true
ip link del ${UIF} 2>/dev/null || true
if [ -f ${STATE}/isisd.started ]; then pkill -x isisd || true; rm -f ${STATE}/isisd.started; fi
if [ -f ${STATE}/sysctl.prev ]; then while IFS= read -r kv; do sysctl -qw "\$kv"; done < ${STATE}/sysctl.prev; rm -f ${STATE}/sysctl.prev; fi
EOF
}

run_root() {  # run a shell script (stdin) as root, locally or over SSH
  if [ -n "${A05_ROUTER_SSH:-}" ]; then ssh -o BatchMode=yes "$A05_ROUTER_SSH" "sudo -n bash -s"; else sudo bash -s; fi
}
run_vtysh() {  # feed vtysh commands (stdin) to FRR
  local cmds; cmds="$(cat)"
  printf '%s\n' "$cmds" | { if [ -n "${A05_ROUTER_SSH:-}" ]; then ssh -o BatchMode=yes "$A05_ROUTER_SSH" "sudo -n vtysh"; else sudo vtysh; fi; } \
    | grep -E '^%|[Ee]rror|[Uu]nknown command' >&2 || true
}

case "${1:-}" in
  show)
    echo "# shell (as root on ${A05_ROUTER_SSH:-this host})"; host_apply; echo
    echo "# vtysh"; vtysh_apply ;;
  apply)
    host_apply | run_root
    vtysh_apply | run_vtysh
    echo "applied. check: $0 status" ;;
  remove)
    vtysh_remove | run_vtysh || true
    host_remove | run_root
    echo "removed" ;;
  status)
    for c in "show isis neighbor" "show segment-routing srv6 locator" "show bgp ipv4 vpn summary" "show bgp ipv4 vpn" "show ip route vrf ${VRF}"; do
      echo "### $c"
      if [ -n "${A05_ROUTER_SSH:-}" ]; then ssh -o BatchMode=yes "$A05_ROUTER_SSH" "sudo -n vtysh -c '$c'"; else sudo vtysh -c "$c"; fi
    done ;;
  *) echo "usage: $0 show|apply|remove|status" >&2; exit 2 ;;
esac
