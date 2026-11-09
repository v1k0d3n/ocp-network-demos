#!/usr/bin/env bash
# Pre-flight checks driven by lab.yml `requires:`. Fails before anything is created.
# shellcheck source=lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

version_ge() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" = "$2" ]; }

preflight() {
  local id="$1" dir min_ocp min_nodes ver nodes op csvs found failed=0 NL=$'\n'
  dir="$(lab_dir "$id")"
  info "pre-flight: $id"

  min_ocp="$(yq -r '.requires.min_ocp // ""' "$dir/lab.yml")"
  if [ -n "$min_ocp" ]; then
    ver="$(oc get clusterversion version -o jsonpath='{.status.desired.version}' 2>/dev/null || true)"
    if [ -z "$ver" ]; then warn "cannot read cluster version (missing RBAC?); skipping version check"
    elif version_ge "$ver" "$min_ocp"; then ok "OpenShift $ver >= $min_ocp"
    else warn "OpenShift $ver < required $min_ocp"; failed=1; fi
  fi

  min_nodes="$(yq -r '.requires.min_nodes // 1' "$dir/lab.yml")"
  nodes="$(oc get nodes --no-headers 2>/dev/null | wc -l | tr -d ' ')"
  if [ "${nodes:-0}" -ge "$min_nodes" ]; then ok "$nodes node(s) >= $min_nodes"
  else warn "$nodes node(s) < required $min_nodes (topology: $(yq -r '.topology // "?"' "$dir/lab.yml"))"; failed=1; fi

  csvs="$(oc get csv -A -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}' 2>/dev/null | sort -u || true)"
  for op in $(yq -r '.requires.operators // [] | .[]' "$dir/lab.yml"); do
    case "$NL$csvs" in *"$NL$op"*) found=1;; *) found=0;; esac
    if [ "$found" -eq 1 ]; then ok "operator present: $op"
    else warn "operator missing: $op (an admin can install it: labs bootstrap)"; failed=1; fi
  done

  # OVN bridge mappings (Localnet labs): each must exist on at least one node.
  local bm mappings
  if [ "$(yq -r '.requires.bridge_mappings // [] | length' "$dir/lab.yml")" -gt 0 ]; then
    mappings="$(oc get nodenetworkstates -o json 2>/dev/null \
      | yq -p json -r '.items[] | (.status.currentState.ovn["bridge-mappings"] // [])[] | .localnet' 2>/dev/null | sort -u || true)"
    for bm in $(yq -r '.requires.bridge_mappings // [] | .[] | envsubst' "$dir/lab.yml"); do
      case "$NL$mappings$NL" in
        *"$NL$bm$NL"*)
          ok "bridge mapping present: $bm"
          # A mapped bridge whose uplink is already a VLAN subinterface (e.g.
          # bond0.100) carries only that VLAN; tagged Localnet traffic on it would
          # be double-tagged and never reach the intended VLAN.
          local tagged_uplinks
          tagged_uplinks="$(oc get nodenetworkstates -o json 2>/dev/null | yq -p json -r '
            .items[] | .status.currentState as $s
            | ($s.ovn["bridge-mappings"] // [])[] | select(.localnet == "'"$bm"'") | .bridge as $br
            | ($s.interfaces // [])[] | select(.name == $br and .type == "ovs-bridge")
            | (.bridge.port // [])[] | .name as $p
            | ($s.interfaces // [])[] | select(.name == $p and .type == "vlan") | .name' 2>/dev/null | sort -u | tr '\n' ' ' || true)"
          [ -z "$tagged_uplinks" ] || warn "bridge mapping $bm uses a bridge whose uplink is a VLAN subinterface (${tagged_uplinks% }); VLAN-tagged Localnet networks on it won't reach other VLANs. Map a bridge on a trunk port instead."
          ;;
        *) warn "bridge mapping '$bm' not found on any node (admin step: components/kubernetes-nmstate/README.md)"; failed=1 ;;
      esac
    done
  fi

  for op in $(yq -r '.requires.components // [] | .[]' "$dir/lab.yml"); do
    info "requires component '$op' (installed by an admin, see components/$op/README.md)"
  done

  [ "$failed" -eq 0 ] || die "pre-flight failed for $id"
}
