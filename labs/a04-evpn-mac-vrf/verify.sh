#!/usr/bin/env bash
# Verification for a04-evpn-mac-vrf. Run via: labs verify a04-evpn-mac-vrf
. "$OND_ROOT/lib/verify.sh"

NS="$A04_NAMESPACE"
NET="$A04_NETWORK"
VM="$A04_VM_NAME"

# Cluster prerequisites for EVPN (set once by an admin, not by this lab)
gw="$(oc get network.operator cluster -o jsonpath='{.spec.defaultNetwork.ovnKubernetesConfig.gatewayConfig.routingViaHost}/{.spec.defaultNetwork.ovnKubernetesConfig.gatewayConfig.ipForwarding}' 2>/dev/null || true)"
[ "$gw" = "true/Global" ] && pass "gateway is routingViaHost=true, ipForwarding=Global (required for EVPN)" \
  || fail "gateway config is '${gw:-unreadable}', EVPN needs routingViaHost=true and ipForwarding=Global"

# Underlay
acc="$(oc get vtep "$NET-vtep" -o jsonpath='{.status.conditions[?(@.type=="Accepted")].status}' 2>/dev/null || true)"
[ "$acc" = "True" ] && pass "VTEP $NET-vtep is accepted (one address per node in ${A04_VTEP_CIDR})" \
  || fail "VTEP $NET-vtep is not accepted (Accepted=${acc:-missing}); check that each node has exactly one address in ${A04_VTEP_CIDR}"
sessions="$(oc get bgpsessionstates -n openshift-frr-k8s -o json 2>/dev/null \
  | yq -p json -r '.items[] | select(.status.peer == "'"$A04_ROUTER_ADDRESS"'" and ((.status.vrf // "") == "")) | .status.bgpStatus' 2>/dev/null || true)"
if [ -n "$sessions" ] && ! printf '%s\n' "$sessions" | grep -qv '^Established$'; then
  pass "underlay BGP session to $A04_ROUTER_ADDRESS is Established on every node ($(printf '%s\n' "$sessions" | wc -l | tr -d ' '))"
else
  fail "underlay BGP session to $A04_ROUTER_ADDRESS is not Established (states: $(printf '%s' "${sessions:-none}" | tr '\n' ' '))"
fi

# The purple network
created="$(oc get clusteruserdefinednetwork "$NET" -o jsonpath='{.status.conditions[?(@.type=="NetworkCreated")].status}' 2>/dev/null || true)"
[ "$created" = "True" ] && pass "EVPN network $NET is created (VNI ${A04_VNI}, RT ${A04_ROUTE_TARGET})" \
  || fail "EVPN network $NET is not created (NetworkCreated=${created:-missing})"
ra="$(oc get routeadvertisements "$NET" -o jsonpath='{.status.conditions[?(@.type=="Accepted")].status}' 2>/dev/null || true)"
[ "$ra" = "True" ] && pass "RouteAdvertisements $NET is accepted" || fail "RouteAdvertisements $NET is not accepted (${ra:-missing})"

# Workloads
ip_client="$(primary_udn_ip "$NS" client 2>/dev/null || true)"
[ -n "$ip_client" ] && pass "test pod has $ip_client on $NET" || fail "test pod has no address on $NET"
vm_ip=""
phase="$(oc get vmi "$VM" -n "$NS" -o jsonpath='{.status.phase}' 2>/dev/null || true)"
if [ "$phase" = "Running" ]; then
  wait_for 180 sh -c "oc get vmi $VM -n $NS -o jsonpath='{.status.interfaces[0].ipAddress}' | grep -q ." || true
  vm_ip="$(oc get vmi "$VM" -n "$NS" -o jsonpath='{.status.interfaces[0].ipAddress}')"
  vm_mac="$(oc get vmi "$VM" -n "$NS" -o jsonpath='{.status.interfaces[0].mac}')"
  pass "VM $VM is running (${vm_ip:-no IP yet}, ${vm_mac:-no MAC yet})"
else
  fail "VM $VM is not running (phase: ${phase:-none})"
fi

# Across the EVPN fabric: the test host behind the router is on the same segment
if wait_for 120 icmp_ping "$NS" client "$A04_EXTERNAL_IP"; then
  pass "test pod reaches the host behind the router ($A04_EXTERNAL_IP), same subnet, over VXLAN"
else
  fail "test pod cannot reach the host behind the router ($A04_EXTERNAL_IP); is router/evpn-peer.sh applied?"
fi
if [ -n "$vm_ip" ] && wait_for 240 http_get "$NS" client "http://$vm_ip:8080/"; then
  pass "test pod reaches the VM's web server ($vm_ip:8080)"
else
  fail "test pod cannot reach the VM's web server (${vm_ip:-no IP}:8080)"
fi

# Optional: the router's view (needs A04_ROUTER_SSH and passwordless sudo there)
if [ -n "${A04_ROUTER_SSH:-}" ] && [ -n "$vm_ip" ]; then
  rssh() { ssh -o BatchMode=yes -o ConnectTimeout=8 "$A04_ROUTER_SSH" "$@"; }
  if rssh "sudo -n vtysh -c 'show evpn mac vni ${A04_VNI}'" 2>/dev/null | grep -i "${vm_mac:-none}" | grep -qi remote; then
    pass "router learned the VM's MAC ${vm_mac} over EVPN (remote, VNI ${A04_VNI})"
  else
    fail "router has no remote EVPN MAC entry for the VM (${vm_mac:-unknown}) on VNI ${A04_VNI}"
  fi
  expect_success "host behind the router pings the VM ($vm_ip), from outside the cluster" \
    rssh "sudo -n ip netns exec ${NET%-net}-ext ping -c 3 -W 2 $vm_ip"
else
  info "set A04_ROUTER_SSH to also check the router's EVPN table and ping from the router side"
fi

verify_summary
