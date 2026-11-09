#!/usr/bin/env bash
# Verification for c02-localnet-vlan. Run via: labs verify c02-localnet-vlan
. "$OND_ROOT/lib/verify.sh"

NS=lab-c02-vlan

# The network
created="$(oc get clusteruserdefinednetwork lab-c02-vlan -o jsonpath='{.status.conditions[?(@.type=="NetworkCreated")].status}')"
[ "$created" = "True" ] && pass "Localnet network lab-c02-vlan is created (VLAN ${C02_VLAN_ID} on ${CLUSTER_PHYSNET_NAME})" || fail "Localnet network lab-c02-vlan is not created (NetworkCreated=${created:-missing})"
expect_success "OVN-Kubernetes generated the NetworkAttachmentDefinition in $NS" \
  oc get network-attachment-definitions lab-c02-vlan -n "$NS"

# The workloads' VLAN interfaces
ip_client="$(secondary_ip "$NS" client vlan0)"
[ "$ip_client" = "$C02_CLIENT_IP" ] && pass "test pod has $C02_CLIENT_IP on vlan0" || fail "test pod's vlan0 address is '${ip_client:-none}', expected $C02_CLIENT_IP"
phase="$(oc get vmi vm -n "$NS" -o jsonpath='{.status.phase}' 2>/dev/null)"
[ "$phase" = "Running" ] && pass "VM is running" || fail "VM is not running (phase: ${phase:-none})"

# Traffic on the VLAN. The VM may still be booting, so give it a few minutes.
if wait_for 240 http_get "$NS" client "http://$C02_VM_IP:8080/"; then
  pass "test pod reaches the VM's web server on the VLAN ($C02_VM_IP)"
else
  fail "test pod cannot reach the VM on the VLAN ($C02_VM_IP:8080)"
fi
expect_success "test pod reaches the VLAN's gateway $C02_GATEWAY_IP (traffic leaves the node, tagged VLAN $C02_VLAN_ID)" \
  icmp_ping "$NS" client "$C02_GATEWAY_IP"

verify_summary
