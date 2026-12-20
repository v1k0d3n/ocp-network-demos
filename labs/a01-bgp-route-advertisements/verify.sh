#!/usr/bin/env bash
# Verification for a01-bgp-route-advertisements. Run via: labs verify a01-bgp-route-advertisements
. "$OND_ROOT/lib/verify.sh"

NS="$A01_NAMESPACE"; NET="$A01_NETWORK"; N="$A01_NAME"; RTR="$A01_ROUTER_ADDRESS"

vm_ip() {
  wait_for 180 sh -c "oc get vmi $1 -n $NS -o jsonpath='{.status.interfaces[0].ipAddress}' | grep -q ." || true
  oc get vmi "$1" -n "$NS" -o jsonpath='{.status.interfaces[0].ipAddress}' 2>/dev/null
}
pod_ip() { primary_udn_ip "$NS" "$1"; }

info "the network and its advertisement"
created="$(oc get clusteruserdefinednetwork "$NET" -o jsonpath='{.status.conditions[?(@.type=="NetworkCreated")].status}' 2>/dev/null || true)"
[ "$created" = "True" ] && pass "network $NET is created" || fail "network $NET is not created (${created:-missing})"
ra="$(oc get routeadvertisements "$NET" -o jsonpath='{.status.conditions[?(@.type=="Accepted")].status}' 2>/dev/null || true)"
[ "$ra" = "True" ] && pass "RouteAdvertisements $NET is accepted (default VRF; PodNetwork and EgressIP)" \
  || fail "RouteAdvertisements $NET is not accepted (${ra:-missing})"
sessions="$(oc get bgpsessionstates -n openshift-frr-k8s -o json 2>/dev/null \
  | yq -p json -r '.items[] | select(.status.peer == "'"$RTR"'") | (.status.vrf // "") + "=" + .status.bgpStatus' 2>/dev/null | sort -u || true)"
if [ -n "$sessions" ] && ! printf '%s\n' "$sessions" | grep -qv '^=Established$'; then
  pass "the default-VRF BGP session to $RTR is Established"
else
  fail "the BGP session to $RTR is not Established in the default VRF (vrf=state: $(printf '%s' "${sessions:-none}" | tr '\n' ' '))"
fi

info "the EgressIPs"
for kind in pods vms; do
  var="A01_EGRESS_IP_$(printf '%s' "$kind" | tr a-z A-Z)"; want="${!var}"
  got="$(oc get egressip "$N-egress-$kind" -o jsonpath='{.status.items[0].egressIP}' 2>/dev/null || true)"
  [ "$got" = "$want" ] && pass "EgressIP $N-egress-$kind ($want) is assigned to node $(oc get egressip "$N-egress-$kind" -o jsonpath='{.status.items[0].node}')" \
    || fail "EgressIP $N-egress-$kind is not assigned (status: '${got:-none}', expected $want)"
done

info "what each node tells the router"
for pod in $(oc get pods -n openshift-frr-k8s -l app=frr-k8s -o name 2>/dev/null); do
  node="$(oc get "$pod" -n openshift-frr-k8s -o jsonpath='{.spec.nodeName}')"
  adv="$(oc exec -n openshift-frr-k8s "$pod" -c frr -- vtysh -c "show bgp ipv4 unicast neighbors $RTR advertised-routes" 2>/dev/null || true)"
  pfx="$(printf '%s\n' "$adv" | grep -oE "${A01_SUBNET%.*}\.[0-9]+/$A01_HOST_SUBNET" | head -1 || true)"
  [ -n "$pfx" ] && pass "node $node advertises its slice of $NET ($pfx) to $RTR" \
    || fail "node $node does not advertise a /$A01_HOST_SUBNET of $A01_SUBNET to $RTR"
  for ip in "$A01_EGRESS_IP_PODS" "$A01_EGRESS_IP_VMS"; do
    if [ "$(oc get egressip -o jsonpath="{.items[?(@.spec.egressIPs[0]==\"$ip\")].status.items[0].node}")" = "$node" ]; then
      printf '%s\n' "$adv" | grep -q " $ip/32 " && pass "node $node advertises the EgressIP $ip/32 to $RTR" \
        || fail "node $node holds EgressIP $ip but does not advertise $ip/32 to $RTR"
    fi
  done
done

info "the workloads, at their own addresses"
v1="$(vm_ip "$N-vm-01")"; v2="$(vm_ip "$N-vm-02")"
for v in "$N-vm-01=$v1" "$N-vm-02=$v2"; do
  [ -n "${v#*=}" ] && pass "VM ${v%%=*} has ${v#*=} on $NET" || fail "VM ${v%%=*} has no address yet"
done
p1="$(pod_ip "$N-pod-01")"
[ -n "$p1" ] && pass "pod $N-pod-01 has $p1 on $NET" || fail "pod $N-pod-01 has no address on $NET"
if [ -n "$v1" ] && wait_for 120 oc exec -n "$NS" "$N-pod-01" -- curl -s -m 5 -o /dev/null --fail "http://$v1:8080/"; then
  pass "inside the network: $N-pod-01 reaches $N-vm-01 at http://$v1:8080/"
else
  fail "inside the network: $N-pod-01 cannot reach $N-vm-01 (${v1:-no IP}:8080); the VM may still be booting"
fi

# Optional: inbound from beyond the router, straight to the VM's own address.
if [ -n "${A01_CLIENT_SSH:-}" ]; then
  if [ "$A01_CLIENT_SSH" = "local" ]; then cssh() { sh -c "$*"; }
  else cssh() { ssh -o BatchMode=yes -o ConnectTimeout=8 "$A01_CLIENT_SSH" "$@"; }; fi
  for v in "$N-vm-01=$v1" "$N-vm-02=$v2"; do
    ip="${v#*=}"; [ -n "$ip" ] || continue
    if got="$(cssh "curl -s -m 5 --fail http://$ip:8080/")" && [ "$got" = "${v%%=*}" ]; then
      pass "from beyond the router: http://$ip:8080/ answers '${got}' (the VM's own address, no NAT)"
    else
      fail "from beyond the router: http://$ip:8080/ did not answer ${v%%=*}; does the router accept the network's prefix?"
    fi
  done
else
  info "set A01_CLIENT_SSH (local or user@host) to also test inbound from beyond the router"
fi

# Optional: outbound, each workload's source address as an outside server sees it.
if [ -n "${A01_ECHO_URL:-}" ] && [ "$A01_ECHO_URL" != none ]; then
  src="$(oc exec -n "$NS" "$N-pod-01" -- curl -s -m 5 "$A01_ECHO_URL" 2>/dev/null | tr -d '[:space:]' || true)"
  [ "$src" = "$A01_EGRESS_IP_PODS" ] && pass "outbound: $N-pod-01 arrives at $A01_ECHO_URL from its EgressIP $src" \
    || fail "outbound: $N-pod-01 arrives at $A01_ECHO_URL from '${src:-nothing}', expected $A01_EGRESS_IP_PODS"
  if [ -n "$v1" ]; then
    wait_for 90 sh -c "oc exec -n $NS $N-pod-01 -- curl -s -m 5 --fail http://$v1:8080/egress-source | grep -q ." || true
    src="$(oc exec -n "$NS" "$N-pod-01" -- curl -s -m 5 --fail "http://$v1:8080/egress-source" 2>/dev/null | tr -d '[:space:]' || true)"
    [ "$src" = "$A01_EGRESS_IP_VMS" ] && pass "outbound: $N-vm-01 arrives at $A01_ECHO_URL from its EgressIP $src" \
      || fail "outbound: $N-vm-01 arrives at $A01_ECHO_URL from '${src:-nothing}', expected $A01_EGRESS_IP_VMS"
  fi
else
  info "set A01_ECHO_URL to also check each workload's outbound source address"
fi

verify_summary
