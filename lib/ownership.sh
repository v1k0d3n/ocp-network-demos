#!/usr/bin/env bash
# Ownership: never adopt, overwrite or delete an object this framework did not create.
#
# Every object a lab creates carries ocp-network-demos/lab=<id>. Before deploy,
# `plan` looks up each rendered object on the cluster:
#   create    - not on the cluster yet
#   update    - already there and owned by this lab (re-deploy)
#   CONFLICT  - already there but unmanaged, or owned by a different lab
# Deploy refuses to run when anything is in CONFLICT, and destroy only deletes
# objects that carry this lab's label.
# shellcheck source=lib/render.sh
. "$(dirname "${BASH_SOURCE[0]}")/render.sh"

# Kinds that `labs inventory` reports (silently skipped when not installed).
OND_INVENTORY_KINDS="${OND_INVENTORY_KINDS:-clusteruserdefinednetworks.k8s.ovn.org userdefinednetworks.k8s.ovn.org network-attachment-definitions.k8s.cni.cncf.io nodenetworkconfigurationpolicies.nmstate.io routeadvertisements.k8s.ovn.org frrconfigurations.frrk8s.metallb.io ipaddresspools.metallb.io l2advertisements.metallb.io bgpadvertisements.metallb.io bgppeers.metallb.io egressips.k8s.ovn.org adminnetworkpolicies.policy.networking.k8s.io baselineadminnetworkpolicies.policy.networking.k8s.io multi-networkpolicies.k8s.cni.cncf.io}"

# object_state: one rendered object on stdin -> "absent" | "unmanaged" | "owned:<lab>" | "unknown-kind"
object_state() {
  local doc live
  doc="$(cat)"
  if ! live="$(printf '%s\n' "$doc" | oc get -f - -o json --ignore-not-found 2>&1)"; then
    case "$live" in
      *"no matches for kind"*|*"the server doesn't have a resource type"*) echo "unknown-kind"; return 0 ;;
      *NotFound*|*"not found"*) echo "absent"; return 0 ;;
      *) die "cannot read object state: $live" ;;
    esac
  fi
  [ -n "$live" ] || { echo "absent"; return 0; }
  # -> "<name>|<lab label>" (empty fields when absent / unlabeled)
  live="$(printf '%s\n' "$live" | yq -p json -r '(.items[0] // .) | (.metadata.name // "") + "|" + (.metadata.labels["ocp-network-demos/lab"] // "")')"
  case "$live" in
    "|"*) echo "absent" ;;
    *"|") echo "unmanaged" ;;
    *) echo "owned:${live#*|}" ;;
  esac
}

# doc_count / doc_at: iterate a multi-document YAML file
doc_count() { yq ea '[.] | length' "$1"; }
doc_at() { yq "select(documentIndex == $2)" "$1"; }
doc_ref() { yq -r '.kind + " " + ((.metadata.namespace // "") + "/" | sub("^/$"; "")) + .metadata.name' | sed 's# /# #'; }

# plan_lab <id>  -> table on stdout; returns 1 if any object is in CONFLICT
plan_lab() {
  local id="$1" tmp n i doc state ref action conflicts=0
  tmp="$(mktemp)"
  render_lab "$id" > "$tmp"
  n="$(doc_count "$tmp")"; i=0
  printf '%-10s %s\n' "ACTION" "OBJECT"
  while [ "$i" -lt "$n" ]; do
    doc="$(doc_at "$tmp" "$i")"
    ref="$(printf '%s\n' "$doc" | doc_ref)"
    state="$(printf '%s\n' "$doc" | object_state)"
    case "$state" in
      absent)        action="create" ;;
      unknown-kind)  action="create"; ref="$ref  (kind not installed yet)" ;;
      "owned:$id")   action="update" ;;
      owned:*)       action="CONFLICT"; ref="$ref  (owned by lab ${state#owned:})"; conflicts=$((conflicts + 1)) ;;
      unmanaged)     action="CONFLICT"; ref="$ref  (exists, not created by ocp-network-demos)"; conflicts=$((conflicts + 1)) ;;
    esac
    printf '%-10s %s\n' "$action" "$ref"
    i=$((i + 1))
  done
  rm -f "$tmp"
  [ "$conflicts" -eq 0 ] || { warn "$conflicts object(s) already exist and are not owned by $id; nothing will be changed"; return 1; }
}

# delete_owned <id> <stage>  -> delete only objects that carry this lab's label
delete_owned() {
  local id="$1" stage="$2" tmp n i doc state ref
  tmp="$(mktemp)"
  render_stage "$id" "$stage" > "$tmp"
  n="$(doc_count "$tmp")"; i=0
  while [ "$i" -lt "$n" ]; do
    doc="$(doc_at "$tmp" "$i")"
    ref="$(printf '%s\n' "$doc" | doc_ref)"
    state="$(printf '%s\n' "$doc" | object_state)"
    case "$state" in
      "owned:$id")
        # Deleting a NodeNetworkConfigurationPolicy leaves its interfaces on the
        # nodes. Mark them absent and let nmstate remove them first.
        if [ "$(printf '%s\n' "$doc" | yq -r '.kind')" = NodeNetworkConfigurationPolicy ]; then
          local nncp; nncp="nncp/$(printf '%s\n' "$doc" | yq -r '.metadata.name')"
          # Wait for nmstate to start on the change (so Available isn't the old
          # status), then for it to finish.
          if printf '%s\n' "$doc" | yq '.spec.desiredState.interfaces[].state = "absent"' \
               | oc apply --server-side --force-conflicts --field-manager="$OND_FIELD_MANAGER" -f - >/dev/null; then
            oc wait "$nncp" --for=condition=Progressing --timeout=60s >/dev/null 2>&1 || true
            if oc wait "$nncp" --for=condition=Available --timeout="${OND_WAIT_TIMEOUT:-300s}" >/dev/null; then
              info "removed the interfaces of $ref from the nodes"
            else
              warn "could not remove the interfaces of $ref; check the nodes after it is deleted"
            fi
          fi
        fi
        printf '%s\n' "$doc" | oc delete -f - --ignore-not-found --wait=true --timeout="${OND_WAIT_TIMEOUT:-300s}" >/dev/null \
                     && info "deleted $ref" || warn "could not delete $ref" ;;
      absent|unknown-kind) ;;
      *) warn "skipped $ref: not owned by $id (${state})" ;;
    esac
    i=$((i + 1))
  done
  rm -f "$tmp"
}

# inventory: networking objects on the cluster and who owns them (read-only)
inventory() {
  local k
  printf '%-36s %-58s %s\n' "KIND" "NAMESPACE/NAME" "OWNER"
  for k in $OND_INVENTORY_KINDS; do
    oc get "$k" -A -o json 2>/dev/null | yq -p json -r '.items[]
      | .kind + "\t" + ((.metadata.namespace // "") + "/" | sub("^/$"; "")) + .metadata.name
        + "\t" + (.metadata.labels["ocp-network-demos/lab"] // "")
        + "\t" + (.metadata.ownerReferences[0].kind // "")' 2>/dev/null \
      | awk -F'\t' '{ o = ($3 != "") ? "lab:" $3 : (($4 != "") ? "generated (" $4 ")" : "unmanaged");
                     printf "%-36s %-58s %s\n", $1, $2, o }' || true
  done
  printf '\n%s\n' "Namespaces with a primary UDN:"
  oc get ns -l k8s.ovn.org/primary-user-defined-network -o json 2>/dev/null \
    | yq -p json -r '.items[] | .metadata.name + "\t" + (.metadata.labels["ocp-network-demos/lab"] // "")' 2>/dev/null \
    | awk -F'\t' '{ printf "  %-40s %s\n", $1, ($2 != "") ? "lab:" $2 : "unmanaged" }' || true
}
