#!/usr/bin/env bash
# Verification for c21-udn-tenant-isolation. Run via: labs verify c21-udn-tenant-isolation
. "$OND_ROOT/lib/verify.sh"

A=lab-c21-tenant-a
B=lab-c21-tenant-b

ip_a="$(primary_udn_ip "$A" server)"
ip_b="$(primary_udn_ip "$B" server)"
svc_a="$(cluster_ip "$A" web)"
svc_b="$(cluster_ip "$B" web)"

[ -n "$ip_a" ] && pass "tenant-a server has a primary UDN address: $ip_a" || fail "tenant-a server has no primary UDN address"
[ -n "$ip_b" ] && pass "tenant-b server has a primary UDN address: $ip_b" || fail "tenant-b server has no primary UDN address"
info "both tenants use ${C21_TENANT_SUBNET}$( [ "$ip_a" = "$ip_b" ] && echo " - and the two servers even have the SAME address" )"

# Inside a tenant: pod-to-pod and Service traffic work
[ "$(http_body "$A" client "http://$ip_a:8080/")" = "tenant-a" ] && pass "tenant-a client reaches tenant-a server on its UDN IP" || fail "tenant-a client cannot reach its own server"
[ "$(http_body "$B" client "http://$ip_b:8080/")" = "tenant-b" ] && pass "tenant-b client reaches tenant-b server on its UDN IP" || fail "tenant-b client cannot reach its own server"
expect_success "tenant-a client reaches its own Service ($svc_a)" http_get "$A" client "http://$svc_a:8080/"
expect_success "tenant-b client reaches its own Service ($svc_b)" http_get "$B" client "http://$svc_b:8080/"

# Across tenants: nothing gets through
body="$(http_body "$A" client "http://$ip_b:8080/")"
[ "$body" != "tenant-b" ] && pass "tenant-a client cannot reach tenant-b's server (got: ${body:-no response})" || fail "tenant-a client reached tenant-b's server"
expect_failure "tenant-a client cannot reach tenant-b's Service ($svc_b)" http_get "$A" client "http://$svc_b:8080/"
expect_failure "tenant-b client cannot reach tenant-a's Service ($svc_a)" http_get "$B" client "http://$svc_a:8080/"

verify_summary
