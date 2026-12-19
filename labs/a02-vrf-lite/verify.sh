#!/usr/bin/env bash
# Verification for a02-vrf-lite. Run via: labs verify a02-vrf-lite
. "$OND_ROOT/lib/verify.sh"

# tcp_open <namespace> <pod> <ip> <port>: a TCP connection from the pod succeeds
tcp_open() { oc exec -n "$1" "$2" -- timeout 5 bash -c "echo > /dev/tcp/$3/$4" >/dev/null 2>&1; }
# vm_ip <namespace> <vm>: the VM's address, as its guest agent reports it (waits up to 3 minutes)
vm_ip() {
  wait_for 180 sh -c "oc get vmi $2 -n $1 -o jsonpath='{.status.interfaces[0].ipAddress}' | grep -q ." || true
  oc get vmi "$2" -n "$1" -o jsonpath='{.status.interfaces[0].ipAddress}' 2>/dev/null
}
frr_pod() { oc get pods -n openshift-frr-k8s -l app=frr-k8s --field-selector "spec.nodeName=$A02_NODE_NAME" -o name 2>/dev/null | head -1; }

FRR="$(frr_pod)"
for T in A B; do
  net_v="A02_NETWORK_$T"; ns_v="A02_NAMESPACE_$T"; name_v="A02_NAME_$T"; sub_v="A02_SUBNET_$T"
  vlan_v="A02_VLAN_$T"; rl_v="A02_ROUTER_LINK_$T"; nl_v="A02_NODE_LINK_$T"
  NET="${!net_v}"; NS="${!ns_v}"; NAME="${!name_v}"; SUB="${!sub_v}"; VLAN="${!vlan_v}"; RL="${!rl_v}"
  IF="$A02_PARENT_IFACE.$VLAN"
  printf '\n  tenant %s (%s, %s)\n' "$NAME" "$NET" "$SUB"

  # The network and its advertisement into its own VRF
  created="$(oc get clusteruserdefinednetwork "$NET" -o jsonpath='{.status.conditions[?(@.type=="NetworkCreated")].status}' 2>/dev/null || true)"
  [ "$created" = "True" ] && pass "network $NET is created" || fail "network $NET is not created (${created:-missing})"
  ra="$(oc get routeadvertisements "$NET" -o jsonpath='{.status.conditions[?(@.type=="Accepted")].status}' 2>/dev/null || true)"
  [ "$ra" = "True" ] && pass "RouteAdvertisements $NET is accepted (targetVRF auto)" || fail "RouteAdvertisements $NET is not accepted (${ra:-missing})"

  # The VLAN link, inside the tenant's VRF
  nncp="$(oc get nncp "$NET-vlan$VLAN" -o jsonpath='{.status.conditions[?(@.type=="Available")].status}' 2>/dev/null || true)"
  [ "$nncp" = "True" ] && pass "node network policy $NET-vlan$VLAN is available" || fail "node network policy $NET-vlan$VLAN is not available (${nncp:-missing})"
  ctrl="$(oc get nns "$A02_NODE_NAME" -o json 2>/dev/null | yq -p json -r '.status.currentState.interfaces[] | select(.name == "'"$IF"'") | .controller // ""' 2>/dev/null || true)"
  [ "$ctrl" = "$NET" ] && pass "$IF is a port of VRF $NET on $A02_NODE_NAME" \
    || fail "$IF is not in VRF $NET on $A02_NODE_NAME (controller: ${ctrl:-none}); after a node reboot, see the README's Limits"

  # One BGP session in the VRF, and the tenant's subnet advertised on it
  st="$(oc get bgpsessionstates -n openshift-frr-k8s -o json 2>/dev/null \
    | yq -p json -r '.items[] | select(.status.peer == "'"$RL"'" and .status.vrf == "'"$NET"'") | .status.bgpStatus' 2>/dev/null | head -1 || true)"
  [ "$st" = "Established" ] && pass "BGP session in VRF $NET to $RL is Established" \
    || fail "BGP session in VRF $NET to $RL is '${st:-missing}'; is the router side configured (router/vrf-lite.sh)?"
  if [ -n "$FRR" ]; then
    adv="$(oc exec -n openshift-frr-k8s "$FRR" -c frr -- vtysh -c "show bgp vrf $NET ipv4 unicast neighbors $RL advertised-routes" 2>/dev/null || true)"
    printf '%s\n' "$adv" | grep -q " $SUB " && pass "$SUB is advertised to $RL inside VRF $NET" \
      || fail "$SUB is not advertised to $RL in VRF $NET"
  else
    fail "no FRR-K8s pod found on $A02_NODE_NAME"
  fi
  # Optional, from the router itself: it learned the subnet inside the same VRF
  if [ -n "${A02_ROUTER_SSH:-}" ]; then
    rt="$(ssh -o BatchMode=yes -o ConnectTimeout=8 "$A02_ROUTER_SSH" "sudo -n vtysh -c 'show ip route vrf $NET $SUB'" 2>/dev/null || true)"
    printf '%s\n' "$rt" | grep -q "^ *\* ${!nl_v:-x}," && pass "the router learned $SUB in VRF $NET, via ${!nl_v}" \
      || fail "the router has no route to $SUB via ${!nl_v:-the node} in VRF $NET"
  fi

  # Workloads, and traffic inside the tenant
  ip1="$(vm_ip "$NS" "$NAME-vm-01")"
  [ -n "$ip1" ] && pass "VM $NAME-vm-01 has $ip1" || fail "VM $NAME-vm-01 has no address yet"
  if [ -n "$ip1" ] && wait_for 240 tcp_open "$NS" "$NAME-pod-01" "$ip1" 22; then
    pass "inside $NAME: $NAME-pod-01 reaches $NAME-vm-01 ($ip1:22)"
  else
    fail "inside $NAME: $NAME-pod-01 cannot reach $NAME-vm-01 (${ip1:-no IP}:22); the VM may still be booting"
  fi
done

# Between tenants: there is no path in the cluster, so the answer is the router's
# (or the firewall behind it). A02_EXPECT_A_TO_B / A02_EXPECT_B_TO_A say what it should be.
printf '\n  between tenants (decided outside the cluster)\n'
cross() { # <from ns> <from pod> <from name> <to ns> <to name> <expect>
  local to_ip; to_ip="$(vm_ip "$4" "$5-vm-01")"
  case "$6" in
    skip) info "skipped $3 -> $5 (expectation: skip)"; return ;;
    open)
      if [ -n "$to_ip" ] && wait_for 60 tcp_open "$1" "$2" "$to_ip" 22; then pass "$3 -> $5 is open, as expected ($2 to $to_ip:22)"
      else fail "$3 -> $5 should be open but $2 cannot reach ${to_ip:-no IP}:22"; fi ;;
    blocked)
      if [ -z "$to_ip" ]; then fail "$5-vm-01 has no address to test against"
      elif tcp_open "$1" "$2" "$to_ip" 22 || tcp_open "$1" "$2" "$to_ip" 22; then fail "$3 -> $5 should be blocked but $2 reached $to_ip:22"
      else pass "$3 -> $5 is blocked, as expected ($2 to $to_ip:22 timed out)"; fi ;;
    *) fail "A02_EXPECT_* must be open, blocked or skip (got '$6')" ;;
  esac
}
cross "$A02_NAMESPACE_A" "$A02_NAME_A-pod-01" "$A02_NAME_A" "$A02_NAMESPACE_B" "$A02_NAME_B" "$A02_EXPECT_A_TO_B"
cross "$A02_NAMESPACE_B" "$A02_NAME_B-pod-01" "$A02_NAME_B" "$A02_NAMESPACE_A" "$A02_NAME_A" "$A02_EXPECT_B_TO_A"

verify_summary
