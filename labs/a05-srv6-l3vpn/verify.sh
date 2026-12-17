#!/usr/bin/env bash
# Verification for a05-srv6-l3vpn. Run via: labs verify a05-srv6-l3vpn
. "$OND_ROOT/lib/verify.sh"

NS="$A05_NAMESPACE"; NET="$A05_NETWORK"; VPN="$A05_VPN"
pe() { oc exec -n openperouter-system ds/router -c frr -- vtysh -c "$1" 2>/dev/null; }

# OpenPERouter itself
for ds in controller router "${NET}-helper"; do
  ready="$(oc get ds "$ds" -n openperouter-system -o jsonpath='{.status.numberReady}/{.status.desiredNumberScheduled}' 2>/dev/null || true)"
  if [ -n "$ready" ] && [ "${ready%/*}" = "${ready#*/}" ] && [ "${ready%/*}" != "0" ]; then
    pass "openperouter-system/$ds is ready on every node ($ready)"
  else
    fail "openperouter-system/$ds is not ready (${ready:-missing})"
  fi
done

# Underlay: IS-IS adjacency, SRv6 locator, the VPN session to the fabric router
isis="$(pe 'show isis neighbor')"
printf '%s\n' "$isis" | grep -q " Up " \
  && pass "IS-IS adjacency is up on ${A05_UNDERLAY_PARENT}.${A05_UNDERLAY_VLAN} ($(printf '%s\n' "$isis" | awk '/ Up /{print $1; exit}'))" \
  || fail "no IS-IS adjacency on the underlay; is the VLAN carried to the router and router/srv6-pe.sh applied?"
pe 'show segment-routing srv6 locator' | grep -q "${A05_LOCATOR} .*Up" \
  && pass "SRv6 uSID locator ${A05_LOCATOR} is up on the PE" \
  || fail "SRv6 locator ${A05_LOCATOR} is not up on the PE"
vpn="$(pe 'show bgp ipv4 vpn summary')"
pfx="$(printf '%s\n' "$vpn" | awk -v n="$A05_FABRIC_LOOPBACK" '$1==n {print $10}')"
if [[ "$pfx" =~ ^[0-9]+$ ]]; then
  pass "BGP VPNv4 session to ${A05_FABRIC_LOOPBACK} (AS ${CLUSTER_ROUTER_BGP_ASN}) is Established, ${pfx} prefixes received"
else
  fail "BGP VPNv4 session to ${A05_FABRIC_LOOPBACK} is not established (${pfx:-no such neighbor})"
fi

# The network and the host side of the L3VPN
created="$(oc get clusteruserdefinednetwork "$NET" -o jsonpath='{.status.conditions[?(@.type=="NetworkCreated")].status}' 2>/dev/null || true)"
[ "$created" = "True" ] && pass "network $NET is created" || fail "network $NET is not created (${created:-missing})"
ra="$(oc get routeadvertisements "$NET" -o jsonpath='{.status.conditions[?(@.type=="Accepted")].status}' 2>/dev/null || true)"
[ "$ra" = "True" ] && pass "RouteAdvertisements $NET is accepted (targetVRF auto)" || fail "RouteAdvertisements $NET is not accepted (${ra:-missing})"
host="$(oc get bgpsessionstates -n openshift-frr-k8s -o json 2>/dev/null \
  | yq -p json -r '.items[] | select(.status.peer == "'"$A05_PE_HOST_PEER"'") | (.status.vrf // "") + "=" + .status.bgpStatus' 2>/dev/null || true)"
if [ -n "$host" ] && ! printf '%s\n' "$host" | grep -qv "^${NET}=Established$"; then
  pass "FRR-K8s peers with the router's veth ($A05_PE_HOST_PEER) inside VRF $NET: Established"
else
  fail "FRR-K8s session to $A05_PE_HOST_PEER in VRF $NET is not Established (vrf=state: $(printf '%s' "${host:-none}" | tr '\n' ' '))"
fi

# The route exchange: the network's prefix leaves with an SRv6 SID, fabric routes come back
pe "show bgp ipv4 vpn" | grep -A1 " ${A05_SUBNET} " | grep -q "sid=" \
  && pass "the PE exports ${A05_SUBNET} into VPN ${VPN} with an SRv6 SID" \
  || fail "the PE does not export ${A05_SUBNET} into the VPN with an SRv6 SID"
fab="$(pe "show ip route vrf ${VPN}" | grep -c "seg6" || true)"
[ "${fab:-0}" -gt 0 ] && pass "the PE's VRF ${VPN} has ${fab} route(s) from the fabric, SRv6-encapsulated" \
  || fail "the PE's VRF ${VPN} has no SRv6 routes from the fabric"

# The CNF
cnf_ip="$(primary_udn_ip "$NS" cnf 2>/dev/null || true)"
[ -n "$cnf_ip" ] && pass "CNF pod has $cnf_ip on $NET" || fail "CNF pod has no address on $NET"

# Optional: across the fabric (needs A05_ROUTER_SSH and the router script's test host)
if [ -n "${A05_ROUTER_SSH:-}" ] && [ -n "${A05_EXTERNAL_IP:-}" ] && [ -n "$cnf_ip" ]; then
  rssh() { ssh -o BatchMode=yes -o ConnectTimeout=8 "$A05_ROUTER_SSH" "$@"; }
  if wait_for 60 rssh "sudo -n ip netns exec ${VPN}-ext curl -s -m 3 -o /dev/null --fail http://$cnf_ip:8080/"; then
    pass "the fabric's test host ($A05_EXTERNAL_IP, VRF $VPN) reaches the CNF ($cnf_ip:8080) over SRv6"
  else
    fail "the fabric's test host cannot reach the CNF ($cnf_ip:8080)"
  fi
  if wait_for 60 http_get "$NS" cnf "http://$A05_EXTERNAL_IP:8080/"; then
    pass "the CNF reaches the fabric's test host ($A05_EXTERNAL_IP:8080) over SRv6"
  else
    fail "the CNF cannot reach the fabric's test host ($A05_EXTERNAL_IP:8080)"
  fi
else
  info "set A05_ROUTER_SSH and A05_EXTERNAL_IP (router/srv6-pe.sh) to also test traffic across the fabric"
fi

# Optional: from the LAN through the gateway/firewall (A05_CLIENT_SSH=user@host or local)
if [ -n "${A05_CLIENT_SSH:-}" ] && [ -n "$cnf_ip" ]; then
  if [ "$A05_CLIENT_SSH" = "local" ]; then cssh() { sh -c "$*"; }
  else cssh() { ssh -o BatchMode=yes -o ConnectTimeout=8 "$A05_CLIENT_SSH" "$@"; }; fi
  if wait_for 60 cssh "curl -s -m 3 -o /dev/null --fail http://$cnf_ip:8080/"; then
    pass "a LAN client reaches the CNF ($cnf_ip:8080) through the gateway and the SRv6 fabric"
  else
    fail "a LAN client cannot reach the CNF ($cnf_ip:8080); does the gateway learn and permit ${A05_SUBNET}?"
  fi
else
  info "set A05_CLIENT_SSH (user@host, or local) to also test from the LAN through the gateway"
fi

verify_summary
