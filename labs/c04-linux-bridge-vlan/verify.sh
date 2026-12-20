#!/usr/bin/env bash
# Verification for c04-linux-bridge-vlan. Run via: labs verify c04-linux-bridge-vlan
. "$OND_ROOT/lib/verify.sh"

NS="$C04_NAMESPACE"; NET="$C04_NETWORK"; ISO="${C04_NETWORK}-isolated"
VM1="$C04_VM1_NAME"; VM2="$C04_VM2_NAME"; BR="$C04_BRIDGE"

# nad_field <name> <jq-style path>: a field of the NAD's CNI config
nad_field() {
  oc get network-attachment-definitions "$1" -n "$NS" -o json \
    | yq -p json -r '.spec.config | from_yaml | '"$2"' // ""'
}
# vm_says <vm-ip> <path>: what the VM's web server answers (empty if no answer)
vm_says() { http_body "$NS" client "http://$1:8080/$2"; }
serves() { [ "$(vm_says "$1" "")" = "$2" ]; }
# vm_vlan_ip <vm>: the VLAN NIC's address as the guest agent reports it
vm_vlan_ip() { oc get vmi "$1" -n "$NS" -o jsonpath='{.status.interfaces[?(@.name=="vlan")].ipAddress}' 2>/dev/null; }

# The bridge: the lab's own (C04_NIC set) or an existing one (left alone)
bridge_type="$(oc get nodenetworkstates -o json \
  | yq -p json -r '[.items[].status.currentState.interfaces[] | select(.name == "'"$BR"'") | .type] | .[0] // ""')"
if [ -n "${C04_NIC:-}" ]; then
  avail="$(oc get nncp "lab-c04-$BR" -o jsonpath='{.status.conditions[?(@.type=="Available")].status}' 2>/dev/null)"
  [ "$avail" = "True" ] && pass "policy lab-c04-$BR is Available (bridge $BR on $C04_NIC)" || fail "policy lab-c04-$BR is not Available (${avail:-missing})"
else
  pass "C04_NIC is empty: using the existing bridge $BR, and the lab created no NodeNetworkConfigurationPolicy"
fi
[ "$bridge_type" = "linux-bridge" ] && pass "$BR is a Linux bridge on the node" || fail "$BR is not a Linux bridge on any node (type: ${bridge_type:-not found})"

# The two networks
for n in "$NET" "$ISO"; do
  shape="$(nad_field "$n" '.type + "/" + .bridge + "/" + (.vlan | tostring)')"
  [ "$shape" = "cnv-bridge/$BR/$C04_VLAN_ID" ] && pass "NetworkAttachmentDefinition $n is cnv-bridge on $BR, VLAN $C04_VLAN_ID" || fail "NetworkAttachmentDefinition $n is '${shape:-missing}', expected cnv-bridge/$BR/$C04_VLAN_ID"
done
[ "$(nad_field "$ISO" '.portIsolation')" = "true" ] && pass "$ISO has portIsolation: true" || fail "$ISO does not set portIsolation"
[ "$(nad_field "$NET" '.portIsolation')" != "true" ] && pass "$NET does not isolate its ports" || fail "$NET sets portIsolation"

# The workloads' VLAN addresses (the VMs may still be booting)
ip_client="$(secondary_ip "$NS" client vlan0)"
[ "$ip_client" = "$C04_CLIENT_IP" ] && pass "test pod has $C04_CLIENT_IP on vlan0 ($NET)" || fail "test pod's vlan0 address is '${ip_client:-none}', expected $C04_CLIENT_IP"
for pair in "$VM1:$C04_VM1_IP" "$VM2:$C04_VM2_IP"; do
  vm="${pair%%:*}"; ip="${pair#*:}"
  phase="$(oc get vmi "$vm" -n "$NS" -o jsonpath='{.status.phase}' 2>/dev/null)"
  [ "$phase" = "Running" ] && pass "VM $vm is running" || fail "VM $vm is not running (phase: ${phase:-none})"
  if wait_for 240 serves "$ip" "$vm"; then
    pass "test pod reaches $vm's web server on $ip (a non-isolated port reaches an isolated one)"
  else
    fail "test pod cannot reach $vm on $ip:8080"
  fi
  got="$(vm_vlan_ip "$vm")"
  [ "$got" = "$ip" ] && pass "$vm reports $ip on its VLAN NIC ($ISO)" || fail "$vm reports '${got:-nothing}' on its VLAN NIC, expected $ip"
done

# Off the node: the VLAN's gateway answers the pod and both VMs
expect_success "test pod reaches the VLAN's gateway $C04_GATEWAY_IP (traffic leaves the node, tagged VLAN $C04_VLAN_ID)" \
  icmp_ping "$NS" client "$C04_GATEWAY_IP"
for pair in "$VM1:$C04_VM1_IP" "$VM2:$C04_VM2_IP"; do
  vm="${pair%%:*}"; ip="${pair#*:}"
  got="$(vm_says "$ip" "ping/$C04_GATEWAY_IP")"
  [ "$got" = "reachable" ] && pass "$vm pings the gateway $C04_GATEWAY_IP (an isolated port still reaches the uplink)" || fail "$vm cannot ping the gateway (got: ${got:-no response})"
done

# Port isolation: the two VMs share a bridge and a VLAN, but not a segment
got="$(vm_says "$C04_VM1_IP" "ping/$C04_VM2_IP")"
[ "$got" = "unreachable" ] && pass "$VM1 cannot ping $VM2 (both ports are isolated)" || fail "$VM1 -> $VM2 ping: expected unreachable, got ${got:-no response}"
got="$(vm_says "$C04_VM2_IP" "ping/$C04_VM1_IP")"
[ "$got" = "unreachable" ] && pass "$VM2 cannot ping $VM1 (both ports are isolated)" || fail "$VM2 -> $VM1 ping: expected unreachable, got ${got:-no response}"
got="$(vm_says "$C04_VM1_IP" "fetch/$C04_VM2_IP")"
[ "$got" = "unreachable" ] && pass "$VM1 cannot fetch $VM2's web page either" || fail "$VM1 -> $VM2 fetch: expected unreachable, got ${got:-no response}"

verify_summary
