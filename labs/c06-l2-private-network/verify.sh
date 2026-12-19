#!/usr/bin/env bash
# Verification for c06-l2-private-network. Run via: labs verify c06-l2-private-network
. "$OND_ROOT/lib/verify.sh"

NET="$C06_NETWORK"
A="$C06_NAMESPACE_A"
B="$C06_NAMESPACE_B"
VM1="$C06_VM1_NAME"
VM2="$C06_VM2_NAME"

# vm_private <namespace> <vm> <field>: a field of the VM's "private" interface
# in the VMI status (ipAddress, or interfaceName as the guest sees it)
vm_private() { oc get vmi "$2" -n "$1" -o jsonpath="{.status.interfaces[?(@.name==\"private\")].$3}" 2>/dev/null; }
# serves <ip> <name>: the web server on <ip> answers the client pod with <name>
serves() { [ "$(http_body "$A" client "http://$1:8080/")" = "$2" ]; }

# The network: Layer2, secondary, no uplink, offered in both namespaces
created="$(oc get clusteruserdefinednetwork "$NET" -o jsonpath='{.status.conditions[?(@.type=="NetworkCreated")].status}')"
[ "$created" = "True" ] && pass "network $NET is created" || fail "network $NET is not created (NetworkCreated=${created:-missing})"
shape="$(oc get clusteruserdefinednetwork "$NET" -o json | yq -p json -r '.spec.network | .topology + "/" + .layer2.role + "/" + (.layer2.subnets | join(",")) + "/" + ((.localnet // {}) | length | tostring)')"
[ "$shape" = "Layer2/Secondary/${C06_PRIVATE_SUBNET}/0" ] && pass "$NET is a Layer2 secondary network on ${C06_PRIVATE_SUBNET} with no physical network (no uplink)" || fail "$NET has an unexpected shape: $shape"
expect_success "NetworkAttachmentDefinition $NET exists in $A" oc get network-attachment-definitions "$NET" -n "$A"
expect_success "NetworkAttachmentDefinition $NET exists in $B" oc get network-attachment-definitions "$NET" -n "$B"

# Workloads and their private addresses (the VMs may still be booting)
ip_vm1=""; ip_vm2=""
vm_ips() { ip_vm1="$(vm_private "$A" "$VM1" ipAddress)"; ip_vm2="$(vm_private "$B" "$VM2" ipAddress)"; [ -n "$ip_vm1" ] && [ -n "$ip_vm2" ]; }
wait_for 120 vm_ips; vm_ips
[ -n "$ip_vm1" ] && pass "$VM1 ($A) has private address $ip_vm1" || fail "$VM1 has no private address"
[ -n "$ip_vm2" ] && pass "$VM2 ($B) has private address $ip_vm2" || fail "$VM2 has no private address"
ip_client="$(secondary_ip "$A" client private0)"
[ -n "$ip_client" ] && pass "client pod has private address $ip_client on private0" || fail "client pod has no address on private0"
mtu="$(oc exec -n "$A" client -- cat /sys/class/net/private0/mtu 2>/dev/null)"
[ "$mtu" = "$C06_MTU" ] && pass "private0 MTU is $C06_MTU" || fail "private0 MTU is '${mtu:-unknown}', expected $C06_MTU"

# On the segment: pod to VMs, and VM to VM across the two namespaces
if wait_for 240 serves "$ip_vm1" "$VM1"; then
  pass "client reaches $VM1's web server on $ip_vm1"
else
  fail "client cannot reach $VM1 on $ip_vm1:8080"
fi
if wait_for 240 serves "$ip_vm2" "$VM2"; then
  pass "client reaches $VM2's web server on $ip_vm2 (namespace $B)"
else
  fail "client cannot reach $VM2 on $ip_vm2:8080"
fi
expect_success "client pings $VM1 ($ip_vm1)" icmp_ping "$A" client "$ip_vm1"
expect_success "client pings $VM2 ($ip_vm2)" icmp_ping "$A" client "$ip_vm2"
body="$(http_body "$A" client "http://$ip_vm1:8080/fetch/$ip_vm2")"
[ "$body" = "$VM2" ] && pass "$VM1 fetches $VM2's page over the private network ($A -> $B)" || fail "$VM1 cannot fetch $VM2's page (got: ${body:-no response})"
body="$(http_body "$A" client "http://$ip_vm2:8080/fetch/$ip_vm1")"
[ "$body" = "$VM1" ] && pass "$VM2 fetches $VM1's page over the private network ($B -> $A)" || fail "$VM2 cannot fetch $VM1's page (got: ${body:-no response})"
body="$(http_body "$A" client "http://$ip_vm1:8080/ping/$ip_vm2")"
[ "$body" = "reachable" ] && pass "$VM1 pings $VM2" || fail "$VM1 cannot ping $VM2 (got: ${body:-no response})"

# No gateway: the private interfaces carry only their own subnet
if_vm1="$(vm_private "$A" "$VM1" interfaceName)"
routes="$(http_body "$A" client "http://$ip_vm1:8080/routes")"
if [ -n "$if_vm1" ] && [ -n "$routes" ] && ! printf '%s\n' "$routes" | grep "dev $if_vm1" | grep -q via; then
  pass "$VM1 has no route via the private network ($if_vm1 carries only ${C06_PRIVATE_SUBNET})"
else
  fail "$VM1 has a gateway route on its private interface ${if_vm1:-?}: $(printf '%s' "$routes" | grep "dev ${if_vm1:-none}" | tr '\n' ';')"
fi
# /proc/net/route: Iface Destination Gateway ...; gateway 00000000 means "directly connected"
gw_routes="$(oc exec -n "$A" client -- cat /proc/net/route 2>/dev/null | awk '$1 == "private0" && $3 != "00000000"' | wc -l | tr -d ' ')"
[ "$gw_routes" = "0" ] && pass "client has no route via a gateway on private0" || fail "client has $gw_routes gateway route(s) on private0"

# Off the segment: nothing gets in
ifaces="$(oc get pod outsider -n "$B" -o json | yq -p json -r '.metadata.annotations["k8s.v1.cni.cncf.io/network-status"] | from_yaml | map(.interface) | join(",")')"
[ "$ifaces" = "eth0" ] && pass "outsider pod in $B has only eth0 (its namespace is selected, but it didn't ask for the network)" || fail "outsider has interfaces: $ifaces"
expect_failure "outsider cannot ping $VM1's private address $ip_vm1" icmp_ping "$B" outsider "$ip_vm1"
expect_failure "outsider cannot reach $VM2's web server on $ip_vm2 (same namespace as $VM2)" http_get "$B" outsider "http://$ip_vm2:8080/"
pod_ip_vm2="$(oc get vmi "$VM2" -n "$B" -o jsonpath='{.status.interfaces[?(@.name=="default")].ipAddress}')"
expect_failure "outsider cannot reach $VM2's web server through its cluster-network address $pod_ip_vm2 either" \
  http_get "$B" outsider "http://$pod_ip_vm2:8080/"

verify_summary
