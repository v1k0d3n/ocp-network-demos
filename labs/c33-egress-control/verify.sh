#!/usr/bin/env bash
# Verification for c33-egress-control. Run via: labs verify c33-egress-control
. "$OND_ROOT/lib/verify.sh"

NS="$C33_NAMESPACE"; NET="$C33_NETWORK"; VM="$C33_VM_NAME"; EIP="${C33_NETWORK}-egress"

# vm_fetch <url>: the VM fetches <url> (through its /fetch endpoint, asked by the client pod)
vm_fetch() { http_body "$NS" client "http://$vm_ip:8080/fetch?url=$1"; }
# echo_is <expected> <command...>: the command prints exactly <expected>
echo_is() { local want="$1"; shift; [ "$("$@" | tr -d '[:space:]')" = "$want" ]; }
pod_echo() { http_body "$NS" client "$C33_ECHO_URL"; }

# The network: primary Layer3 (EgressIP does not support Layer2 primary networks)
created="$(oc get clusteruserdefinednetwork "$NET" -o jsonpath='{.status.conditions[?(@.type=="NetworkCreated")].status}' 2>/dev/null || true)"
[ "$created" = "True" ] && pass "network $NET is created" || fail "network $NET is not created (${created:-missing})"
shape="$(oc get clusteruserdefinednetwork "$NET" -o jsonpath='{.spec.network.topology}/{.spec.network.layer3.role}' 2>/dev/null || true)"
[ "$shape" = "Layer3/Primary" ] && pass "$NET is a Layer3 primary network" || fail "$NET is '$shape', expected Layer3/Primary"

# The EgressIP is assigned to a node
node="$(oc get egressip "$EIP" -o jsonpath="{.status.items[?(@.egressIP==\"$C33_EGRESS_IP\")].node}" 2>/dev/null || true)"
if [ -n "$node" ]; then
  pass "EgressIP $EIP ($C33_EGRESS_IP) is assigned to node $node"
else
  fail "EgressIP $EIP is not assigned; is a node labeled k8s.ovn.org/egress-assignable, with $C33_EGRESS_IP on its subnet?"
fi

# The EgressFirewall is in place
efw="$(oc get egressfirewall default -n "$NS" -o jsonpath='{.status.status}' 2>/dev/null || true)"
case "$efw" in
  *"EgressFirewall Rules applied"*) pass "EgressFirewall default in $NS is applied" ;;
  *) fail "EgressFirewall default in $NS is not applied (status: ${efw:-missing})" ;;
esac

# Names still resolve: the EgressFirewall allows the cluster DNS Service
expect_success "client pod resolves names through cluster DNS ($C33_DNS_SERVICE_IP is allowed)" \
  wait_for 60 oc exec -n "$NS" client -- getent hosts kubernetes.default.svc.cluster.local

# Workloads
vm_ip=""
phase="$(oc get vmi "$VM" -n "$NS" -o jsonpath='{.status.phase}' 2>/dev/null || true)"
if [ "$phase" = "Running" ]; then
  wait_for 180 sh -c "oc get vmi $VM -n $NS -o jsonpath='{.status.interfaces[0].ipAddress}' | grep -q ." || true
  vm_ip="$(oc get vmi "$VM" -n "$NS" -o jsonpath='{.status.interfaces[0].ipAddress}')"
  pass "VM $VM is running on $NET (${vm_ip:-no IP yet})"
else
  fail "VM $VM is not running (phase: ${phase:-none})"
fi

# Inside the cluster nothing changes: the pod reaches the VM (the EgressFirewall
# only applies to destinations outside the cluster)
if [ -n "$vm_ip" ] && wait_for 240 echo_is "$VM" http_body "$NS" client "http://$vm_ip:8080/"; then
  pass "client pod reaches the VM's web server at $vm_ip:8080 (traffic inside the network is not filtered)"
else
  fail "client pod cannot reach the VM's web server at ${vm_ip:-no IP}:8080"
fi

# The echo server outside the cluster sees the EgressIP, from the pod and from the VM
if wait_for 60 echo_is "$C33_EGRESS_IP" pod_echo; then
  pass "from the pod, $C33_ECHO_URL sees source $C33_EGRESS_IP (the EgressIP)"
else
  fail "from the pod, $C33_ECHO_URL sees '$(pod_echo | tr -d '[:space:]')', expected $C33_EGRESS_IP"
fi
if [ -n "$vm_ip" ] && wait_for 60 echo_is "$C33_EGRESS_IP" vm_fetch "$C33_ECHO_URL"; then
  pass "from the VM, $C33_ECHO_URL sees source $C33_EGRESS_IP (same namespace, same EgressIP)"
else
  fail "from the VM, $C33_ECHO_URL sees '$( [ -n "$vm_ip" ] && vm_fetch "$C33_ECHO_URL" | tr -d '[:space:]')', expected $C33_EGRESS_IP"
fi

# A destination outside the allowlist is blocked. First show that it is up, from
# the echo host (outside the cluster, no EgressFirewall), so the block is real.
if [ -n "${C33_ECHO_SSH:-}" ]; then
  if [ "$C33_ECHO_SSH" = "local" ]; then ehost() { sh -c "$*"; }
  else ehost() { ssh -o BatchMode=yes -o ConnectTimeout=8 -o LogLevel=ERROR "$C33_ECHO_SSH" "$@"; }; fi
  code="$(ehost "curl -s -m 5 -o /dev/null -w '%{http_code}' '$C33_BLOCKED_URL'" 2>/dev/null || true)"
  [ -n "$code" ] && [ "$code" != "000" ] && pass "$C33_BLOCKED_URL answers outside the cluster (HTTP $code from the echo host)" \
    || fail "$C33_BLOCKED_URL does not answer from the echo host either; pick a C33_BLOCKED_URL that is up, or the block test proves nothing"
else
  info "set C33_ECHO_SSH (user@host or local) to also check that $C33_BLOCKED_URL is up outside the cluster"
fi
code="$(oc exec -n "$NS" client -- curl -s -m 5 -o /dev/null -w '%{http_code}' "$C33_BLOCKED_URL" 2>/dev/null || true)"
[ "${code:-000}" = "000" ] && pass "from the pod, $C33_BLOCKED_URL is blocked (not in the allowlist)" \
  || fail "from the pod, $C33_BLOCKED_URL answered HTTP $code; the EgressFirewall did not block it"
body="$( [ -n "$vm_ip" ] && vm_fetch "$C33_BLOCKED_URL" | tr -d '[:space:]')"
[ "$body" = "unreachable" ] && pass "from the VM, $C33_BLOCKED_URL is blocked too" \
  || fail "from the VM, $C33_BLOCKED_URL returned '${body:-no answer from the VM}', expected unreachable"

verify_summary
