#!/usr/bin/env bash
# Verification for __LAB_ID__. Run via: labs verify __LAB_ID__
. "$OND_ROOT/lib/verify.sh"

expect_success "lab namespace exists" oc get namespace lab-__LAB_ID__

verify_summary
