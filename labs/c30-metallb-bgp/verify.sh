#!/usr/bin/env bash
# Verification for c30-metallb-bgp. Run via: labs verify c30-metallb-bgp
. "$OND_ROOT/lib/verify.sh"

NS="$C30_NAMESPACE"; NET="$C30_NETWORK"; VM="$C30_VM_NAME"

# The network and its advertisement
created="$(oc get clusteruserdefinednetwork "$NET" -o jsonpath='{.status.conditions[?(@.type=="NetworkCreated")].status}' 2>/dev/null || true)"
[ "$created" = "True" ] && pass "network $NET is created" || fail "network $NET is not created (${created:-missing})"
ra="$(oc get routeadvertisements "$NET" -o jsonpath='{.status.conditions[?(@.type=="Accepted")].status}' 2>/dev/null || true)"
[ "$ra" = "True" ] && pass "RouteAdvertisements $NET is accepted" || fail "RouteAdvertisements $NET is not accepted (${ra:-missing})"

# One session per node to the router, shared by MetalLB and route advertisements
sessions="$(oc get bgpsessionstates -n openshift-frr-k8s -o json 2>/dev/null \
  | yq -p json -r '.items[] | select(.status.peer == "'"$C30_ROUTER_ADDRESS"'") | (.status.vrf // "") + "=" + .status.bgpStatus' 2>/dev/null || true)"
if [ -n "$sessions" ] && ! printf '%s\n' "$sessions" | grep -qv '^=Established$'; then
  pass "one Established default-VRF session per node to $C30_ROUTER_ADDRESS ($(printf '%s\n' "$sessions" | wc -l | tr -d ' '))"
else
  fail "sessions to $C30_ROUTER_ADDRESS are not one Established default-VRF session per node (vrf=state: $(printf '%s' "${sessions:-none}" | tr '\n' ' '))"
fi

# The VM and its VIP
vm_ip=""
phase="$(oc get vmi "$VM" -n "$NS" -o jsonpath='{.status.phase}' 2>/dev/null || true)"
if [ "$phase" = "Running" ]; then
  wait_for 180 sh -c "oc get vmi $VM -n $NS -o jsonpath='{.status.interfaces[0].ipAddress}' | grep -q ." || true
  vm_ip="$(oc get vmi "$VM" -n "$NS" -o jsonpath='{.status.interfaces[0].ipAddress}')"
  pass "VM $VM is running on $NET (${vm_ip:-no IP yet})"
else
  fail "VM $VM is not running (phase: ${phase:-none})"
fi
lb="$(oc get service "$VM" -n "$NS" -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null || true)"
[ "$lb" = "$C30_VIP" ] && pass "Service $VM has the VIP $C30_VIP from pool $NET" \
  || fail "Service $VM has VIP '${lb:-none}', expected $C30_VIP"
eps="$(oc get endpointslices -n "$NS" -l kubernetes.io/service-name="$VM" -o jsonpath='{.items[*].endpoints[*].addresses[*]}' 2>/dev/null || true)"
[ -n "$eps" ] && pass "Service $VM has endpoints ($eps)" || fail "Service $VM has no endpoints; does the selector match the VM's pod?"

# What each node tells the router: the VIP as a /32 and the network's slice, on the same session
for pod in $(oc get pods -n openshift-frr-k8s -l app=frr-k8s -o name 2>/dev/null); do
  adv="$(oc exec -n openshift-frr-k8s "$pod" -c frr -- vtysh -c "show bgp ipv4 unicast neighbors $C30_ROUTER_ADDRESS advertised-routes" 2>/dev/null || true)"
  node="$(oc get "$pod" -n openshift-frr-k8s -o jsonpath='{.spec.nodeName}')"
  printf '%s\n' "$adv" | grep -q " $C30_VIP/32 " \
    && pass "node $node advertises the VIP $C30_VIP/32 to $C30_ROUTER_ADDRESS" \
    || fail "node $node does not advertise $C30_VIP/32 to $C30_ROUTER_ADDRESS"
  pfx="$(printf '%s\n' "$adv" | grep -oE "${C30_SUBNET%.*}\.[0-9]+/$C30_HOST_SUBNET" | head -1 || true)"
  [ -n "$pfx" ] && pass "node $node advertises its slice of $NET ($pfx) on the same session" \
    || fail "node $node does not advertise a /$C30_HOST_SUBNET of $C30_SUBNET to $C30_ROUTER_ADDRESS"
done

# Optional: from a client beyond the router whose route to the VIP and the subnet
# goes through C30_ROUTER_ADDRESS. C30_CLIENT_SSH=user@host runs the test there;
# C30_CLIENT_SSH=local runs it from this machine.
if [ -n "${C30_CLIENT_SSH:-}" ]; then
  if [ "$C30_CLIENT_SSH" = "local" ]; then cssh() { sh -c "$*"; }
  else cssh() { ssh -o BatchMode=yes -o ConnectTimeout=8 "$C30_CLIENT_SSH" "$@"; }; fi
  if wait_for 60 cssh "curl -s -m 3 -o /dev/null --fail http://$C30_VIP/"; then
    pass "a client beyond the router reaches the VM through the VIP (http://$C30_VIP/)"
  else
    fail "a client beyond the router cannot reach http://$C30_VIP/; does the router accept the /32?"
  fi
  if [ -n "$vm_ip" ] && wait_for 60 cssh "curl -s -m 3 -o /dev/null --fail http://$vm_ip:8080/"; then
    pass "the same client reaches the VM directly at its own address ($vm_ip:8080)"
  else
    fail "the client cannot reach the VM directly (${vm_ip:-no IP}:8080); does the router accept the network's prefix?"
  fi
else
  info "set C30_CLIENT_SSH to also test the VIP and the direct path from a client beyond the router"
fi

verify_summary
