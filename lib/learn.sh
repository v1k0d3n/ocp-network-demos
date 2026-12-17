#!/usr/bin/env bash
# Learning aids: stage explanations, guided walkthroughs, and a live topology view.
# shellcheck source=lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

# interactive: true when we can pause for the learner
interactive() { [ -t 0 ] && [ -t 1 ] && [ -z "${OND_NONINTERACTIVE:-}" ]; }

pause() {
  interactive || return 0
  printf '%s%s%s' "$C_DIM" "${1:-Press Enter to continue (q to quit) }" "$C_OFF"
  local answer; read -r answer || true
  case "$answer" in q|Q) exit 0 ;; esac
}

# say <text>: print a block of prose, indented
say() { printf '%s\n' "$1" | sed 's/^/    /'; }

# stage_explain <lab-id> <stage-index>: the stage's "what just happened" text
stage_explain() {
  local text
  text="$(yq -r ".stages[$2].explain // \"\" | envsubst" "$(lab_dir "$1")/lab.yml")"
  [ -n "$text" ] || return 0
  printf '\n  %sWhat just happened%s\n' "$C_BLU" "$C_OFF"
  say "$text"
  printf '\n'
}

# learn <lab-id>: run labs/<id>/learn/walkthrough.yml step by step
learn() {
  local id="$1" file n i title text predict run notice
  file="$(lab_dir "$id")/learn/walkthrough.yml"
  [ -f "$file" ] || die "lab $id has no learn/walkthrough.yml"
  n="$(yq -r '.steps | length' "$file")"; i=0
  printf '\n%s%s%s\n' "$C_BLU" "$(yq -r '.title // "Walkthrough" | envsubst' "$file")" "$C_OFF"
  say "$(yq -r '.intro // "" | envsubst' "$file")"
  while [ "$i" -lt "$n" ]; do
    title="$(yq -r ".steps[$i].title" "$file")"
    # Prose fields may use ${LAB_VARIABLES}; `run` is shell and expands them itself.
    text="$(yq -r ".steps[$i].text // \"\" | envsubst" "$file")"
    predict="$(yq -r ".steps[$i].predict // \"\" | envsubst" "$file")"
    run="$(yq -r ".steps[$i].run // \"\"" "$file")"
    notice="$(yq -r ".steps[$i].notice // \"\" | envsubst" "$file")"
    printf '\n%s[%d/%d] %s%s\n' "$C_BLU" "$((i + 1))" "$n" "$title" "$C_OFF"
    [ -z "$text" ] || say "$text"
    if [ -n "$predict" ]; then
      printf '\n  %sPredict:%s %s\n' "$C_YLW" "$C_OFF" "$(printf '%s' "$predict" | tr '\n' ' ' | sed 's/ *$//')"
      pause "  Make your guess, then press Enter to check "
    fi
    if [ -n "$run" ]; then
      printf '\n  %s$ %s%s\n' "$C_DIM" "$(printf '%s' "$run" | sed '2,$s/^/    /')" "$C_OFF"
      # Steps may use the helpers in lib/verify.sh (primary_udn_ip, http_body, ...).
      ( . "$OND_ROOT/lib/verify.sh"; set +e; eval "$run" ) 2>&1 | sed 's/^/    /'
    fi
    if [ -n "$notice" ]; then
      printf '\n  %sNotice:%s\n' "$C_GRN" "$C_OFF"
      say "$notice"
    fi
    i=$((i + 1))
    [ "$i" -ge "$n" ] || { printf '\n'; pause; }
  done
  printf '\n'
  ok "walkthrough complete. Explore further with: labs topology $id"
}

# topology <lab-id>: live view of the lab's namespaces, networks, pods and interfaces
topology() {
  local id="$1" ns
  for ns in $(oc get namespace -l "$OND_LAB_LABEL=$id" -o jsonpath='{.items[*].metadata.name}'); do
    printf '\n%snamespace %s%s\n' "$C_BLU" "$ns" "$C_OFF"
    oc get userdefinednetwork -n "$ns" -o json 2>/dev/null | yq -p json -r '.items[]
      | "  network  " + .metadata.name + "  UDN " + .spec.topology + " "
        + ((.spec.layer2.role // .spec.layer3.role // .spec.localnet.role // "") | downcase)
        + "  " + ((.spec.layer2.subnets // .spec.layer3.subnets // []) | map(.cidr // .) | join(", "))' 2>/dev/null || true
    oc get network-attachment-definitions -n "$ns" -o json 2>/dev/null | yq -p json -r '.items[]
      | select((.metadata.ownerReferences // []) | length == 0)
      | "  network  " + .metadata.name + "  NAD (secondary)"' 2>/dev/null || true
    oc get service -n "$ns" -o json 2>/dev/null | yq -p json -r '.items[]
      | "  service  " + .metadata.name + "  " + .spec.clusterIP + "  ports " + (.spec.ports | map(.port | tostring) | join(","))' 2>/dev/null || true
    oc get pod -n "$ns" -o json 2>/dev/null | yq -p json -r '.items[]
      | "  pod      " + .metadata.name + (((.metadata.labels["kubevirt.io/domain"] // "") | select(. != "") | "  (VM " + . + ")") // "") + "\n"
        + ( (.metadata.annotations["k8s.v1.cni.cncf.io/network-status"] // "[]") | from_yaml
            | map("           " + (.interface // "-") + "  " + ((.ips // []) | join(", "))
                  + "  via " + .name + ((.default // false) | tostring | sub("true"; "  <- default route") | sub("false"; "")))
            | join("\n") )' 2>/dev/null || true
  done
  printf '\n%s\n' "Interfaces come from each pod's k8s.v1.cni.cncf.io/network-status annotation."
}
