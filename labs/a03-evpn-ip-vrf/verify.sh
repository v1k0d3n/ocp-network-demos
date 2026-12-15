#!/usr/bin/env bash
# Verification for a03-evpn-ip-vrf. Run via: labs verify a03-evpn-ip-vrf
. "$OND_ROOT/lib/verify.sh"

NS_A="$A03_NAMESPACE_A"; NET_A="$A03_NETWORK_A"
NS_B="$A03_NAMESPACE_B"; NET_B="$A03_NETWORK_B"
VM="$A03_VM_NAME"

# Cluster prerequisites for EVPN (set once by an admin, not by this lab)
gw="$(oc get network.operator cluster -o jsonpath='{.spec.defaultNetwork.ovnKubernetesConfig.gatewayConfig.routingViaHost}/{.spec.defaultNetwork.ovnKubernetesConfig.gatewayConfig.ipForwarding}' 2>/dev/null || true)"
[ "$gw" = "true/Global" ] && pass "gateway is routingViaHost=true, ipForwarding=Global (required for EVPN)" \
  || fail "gateway config is '${gw:-unreadable}', EVPN needs routingViaHost=true and ipForwarding=Global"

# Underlay: the shared VTEP and ONE default-VRF session per node
acc="$(oc get vtep "$A03_VTEP" -o jsonpath='{.status.conditions[?(@.type=="Accepted")].status}' 2>/dev/null || true)"
[ "$acc" = "True" ] && pass "VTEP $A03_VTEP is accepted (shared by every EVPN network)" \
  || fail "VTEP $A03_VTEP is not accepted (Accepted=${acc:-missing}); create it first (see README)"
sessions="$(oc get bgpsessionstates -n openshift-frr-k8s -o json 2>/dev/null \
  | yq -p json -r '.items[] | select(.status.peer == "'"$A03_ROUTER_ADDRESS"'") | (.status.vrf // "") + "=" + .status.bgpStatus' 2>/dev/null || true)"
if [ -n "$sessions" ] && ! printf '%s\n' "$sessions" | grep -qv '^=Established$'; then
  pass "one underlay session per node to $A03_ROUTER_ADDRESS, default VRF, Established ($(printf '%s\n' "$sessions" | wc -l | tr -d ' ')); no per-tenant sessions"
else
  fail "sessions to $A03_ROUTER_ADDRESS are not one Established default-VRF session per node (vrf=state: $(printf '%s' "${sessions:-none}" | tr '\n' ' '))"
fi

# The two IP-VRF networks
for net in "$NET_A" "$NET_B"; do
  reason="$(oc get clusteruserdefinednetwork "$net" -o jsonpath='{.status.conditions[?(@.type=="TransportAccepted")].reason}' 2>/dev/null || true)"
  created="$(oc get clusteruserdefinednetwork "$net" -o jsonpath='{.status.conditions[?(@.type=="NetworkCreated")].status}' 2>/dev/null || true)"
  [ "$reason" = "EVPNTransportAccepted" ] && [ "$created" = "True" ] \
    && pass "network $net is created with EVPN transport (EVPNTransportAccepted)" \
    || fail "network $net: TransportAccepted reason=${reason:-missing}, NetworkCreated=${created:-missing}"
  ra="$(oc get routeadvertisements "$net" -o jsonpath='{.status.conditions[?(@.type=="Accepted")].status}' 2>/dev/null || true)"
  [ "$ra" = "True" ] && pass "RouteAdvertisements $net is accepted" || fail "RouteAdvertisements $net is not accepted (${ra:-missing})"
done

# Workloads
ip_a="$(primary_udn_ip "$NS_A" client 2>/dev/null || true)"
ip_b="$(primary_udn_ip "$NS_B" client 2>/dev/null || true)"
[ -n "$ip_a" ] && pass "tenant A test pod has $ip_a on $NET_A" || fail "tenant A test pod has no address on $NET_A"
[ -n "$ip_b" ] && pass "tenant B test pod has $ip_b on $NET_B" || fail "tenant B test pod has no address on $NET_B"
vm_ip=""
phase="$(oc get vmi "$VM" -n "$NS_A" -o jsonpath='{.status.phase}' 2>/dev/null || true)"
if [ "$phase" = "Running" ]; then
  wait_for 180 sh -c "oc get vmi $VM -n $NS_A -o jsonpath='{.status.interfaces[0].ipAddress}' | grep -q ." || true
  vm_ip="$(oc get vmi "$VM" -n "$NS_A" -o jsonpath='{.status.interfaces[0].ipAddress}')"
  pass "VM $VM is running on $NET_A (${vm_ip:-no IP yet})"
else
  fail "VM $VM is not running (phase: ${phase:-none})"
fi

# Routed, per tenant: each reaches its own subnet behind the router, never the other's
if wait_for 120 http_get "$NS_A" client "http://$A03_EXTERNAL_A_IP:8080/"; then
  pass "tenant A reaches its host behind the router ($A03_EXTERNAL_A_IP), routed over its IP-VRF"
else
  fail "tenant A cannot reach $A03_EXTERNAL_A_IP:8080; is router/evpn-ip-vrf.sh applied?"
fi
if wait_for 120 http_get "$NS_B" client "http://$A03_EXTERNAL_B_IP:8080/"; then
  pass "tenant B reaches its host behind the router ($A03_EXTERNAL_B_IP)"
else
  fail "tenant B cannot reach $A03_EXTERNAL_B_IP:8080; is router/evpn-ip-vrf.sh applied?"
fi
expect_failure "tenant A cannot reach tenant B's host ($A03_EXTERNAL_B_IP): separate IP-VRFs" \
  http_get "$NS_A" client "http://$A03_EXTERNAL_B_IP:8080/"
expect_failure "tenant B cannot reach tenant A's host ($A03_EXTERNAL_A_IP)" \
  http_get "$NS_B" client "http://$A03_EXTERNAL_A_IP:8080/"

# Optional: the router's view (needs A03_ROUTER_SSH and passwordless sudo there)
if [ -n "${A03_ROUTER_SSH:-}" ] && [ -n "$vm_ip" ]; then
  rssh() { ssh -o BatchMode=yes -o ConnectTimeout=8 "$A03_ROUTER_SSH" "$@"; }
  t5="$(rssh "sudo -n vtysh -c 'show bgp l2vpn evpn route type prefix'" 2>/dev/null || true)"
  printf '%s\n' "$t5" | grep -q "RT:${A03_ROUTE_TARGET_A}" \
    && pass "router has EVPN type-5 routes with tenant A's route target ${A03_ROUTE_TARGET_A}" \
    || fail "router has no type-5 route with route target ${A03_ROUTE_TARGET_A}"
  if wait_for 120 rssh "sudo -n ip netns exec ${NET_A%-net}-ext curl -s -m 3 -o /dev/null http://$vm_ip:8080/"; then
    pass "tenant A's host behind the router reaches the VM's web server ($vm_ip:8080)"
  else
    fail "tenant A's host behind the router cannot reach the VM ($vm_ip:8080)"
  fi
  expect_failure "tenant B's host behind the router cannot reach the VM ($vm_ip)" \
    rssh "sudo -n ip netns exec ${NET_B%-net}-ext curl -s -m 3 -o /dev/null http://$vm_ip:8080/"
else
  info "set A03_ROUTER_SSH to also check the router's type-5 routes and reach the VM from behind the router"
fi

verify_summary
