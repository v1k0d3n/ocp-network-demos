#!/usr/bin/env bash
# Rendering: kustomize build -> variable substitution -> framework labels.
#
# Placeholders are ${UPPER_SNAKE} names. Every placeholder must be declared in
# the lab's lab.yml (variables:) or be a shared CLUSTER_* variable from the
# environment profile; anything else is an error. A placeholder that is the
# entire value (e.g. `vlan: ${C02_VLAN_ID}`) is type-inferred (int/bool/str);
# placeholders embedded in longer strings stay strings.
# shellcheck source=lib/common.sh
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

# Export lab.yml defaults for any declared variable not set by the profile.
export_lab_defaults() {
  local id="$1" dir name def i n
  dir="$(lab_dir "$id")"
  n="$(yq -r '.variables // [] | length' "$dir/lab.yml")"
  i=0
  while [ "$i" -lt "$n" ]; do
    name="$(yq -r ".variables[$i].name" "$dir/lab.yml")"
    def="$(yq -r ".variables[$i].default // \"\"" "$dir/lab.yml")"
    if [ -z "${!name:-}" ]; then
      # `optional: true` variables may stay empty (e.g. to skip a stage with `when:`).
      [ -n "$def" ] || [ "$(yq -r ".variables[$i].optional // false" "$dir/lab.yml")" = true ] \
        || die "lab $id: variable $name has no value (set it in $(env_file))"
      export "$name=$def"
    fi
    i=$((i + 1))
  done
}

declared_vars() { yq -r '.variables // [] | .[].name' "$(lab_dir "$1")/lab.yml"; }

# Optional console QuickStart, applied after the last stage like one more stage.
OND_QUICKSTART="learn/quickstart.yaml"
has_quickstart() { [ -f "$(lab_dir "$1")/$OND_QUICKSTART" ]; }

# stage_enabled <id> <index>: a stage with `when: "${VAR}"` is used only when
# that expands to a non-empty value; stages without `when` always are. A
# skipped stage is skipped everywhere: render, plan, deploy, status and destroy.
stage_enabled() {
  local cond
  cond="$(yq -r ".stages[$2].when // \"-\"" "$(lab_dir "$1")/lab.yml")"
  [ "$cond" = "-" ] && return 0
  cond="$(C="$cond" yq -n -r 'strenv(C) | envsubst(nu)')"
  [ -n "$cond" ]
}

# stage_paths <id>: enabled kustomize stages in order, then the QuickStart if the lab has one
stage_paths() {
  local n i=0
  n="$(yq -r '.stages | length' "$(lab_dir "$1")/lab.yml")"
  while [ "$i" -lt "$n" ]; do
    if stage_enabled "$1" "$i"; then yq -r ".stages[$i].path" "$(lab_dir "$1")/lab.yml"; fi
    i=$((i + 1))
  done
  if has_quickstart "$1"; then echo "$OND_QUICKSTART"; fi
}

# render_stage <lab-id> <stage-path>  -> YAML on stdout
# A stage is a kustomize directory, or a plain YAML file (used for learn/quickstart.yaml).
render_stage() {
  local id="$1" stage="$2" dir raw placeholders declared p
  dir="$(lab_dir "$id")"
  if [ -f "$dir/$stage" ]; then
    raw="$(yq '... comments = ""' "$dir/$stage")"   # comments are documentation, not content
  else
    [ -f "$dir/$stage/kustomization.yaml" ] || die "lab $id: $stage/kustomization.yaml not found"
    raw="$(oc kustomize "$dir/$stage")"
  fi
  placeholders="$(printf '%s\n' "$raw" | grep -oE '\$\{[A-Z0-9_]+\}' | sort -u | tr -d '${}' || true)"
  # Capture first: piping into `grep -q` under pipefail can fail spuriously (SIGPIPE).
  declared=" $(declared_vars "$id" | tr '\n' ' ') "
  for p in $placeholders; do
    case "$p" in CLUSTER_*) continue;; esac
    case "$declared" in *" $p "*) ;; *) die "lab $id: placeholder \${$p} in $stage is not declared in lab.yml variables";; esac
  done
  printf '%s\n' "$raw" | OND_LAB_ID="$id" yq '
      (.. | select(tag == "!!str" and test("^\\$\\{[A-Z0-9_]+\\}$"))) |= (envsubst(nu,ne) | from_yaml)
    | (.. | select(tag == "!!str" and test("\\$\\{[A-Z0-9_]+\\}"))) |= envsubst(nu,ne)
    | .metadata.labels["ocp-network-demos/managed"] = "true"
    | .metadata.labels["ocp-network-demos/lab"] = strenv(OND_LAB_ID)
  '
}

# render_lab <lab-id>  -> all stages, in order, as one multi-document stream
render_lab() {
  local id="$1" s first=1
  export_lab_defaults "$id"
  for s in $(stage_paths "$id"); do
    [ "$first" -eq 1 ] || printf -- '---\n'
    first=0
    render_stage "$id" "$s"
  done
}
