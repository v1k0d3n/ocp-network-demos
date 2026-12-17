# 0001: Kustomize as the lab format, a shell CLI as the runner

**Status:** accepted

## Context

Labs are teaching material. Learners should read the same YAML an administrator
would apply, the labs must run against any cluster, and adding a lab must not
touch the rest of the project.

## Decision

- Labs are plain Kustomize, split into ordered stages.
- Variables are `${PLACEHOLDERS}` declared in `lab.yml` and filled from an
  environment profile by `yq` at render time. Undeclared placeholders (other than shared `CLUSTER_*`) fail.
- `bin/labs` (bash + `oc` + `yq`) runs everything. `just` is an optional,
  thin wrapper.
- Menus and lists are generated from `lab.yml`, so labs are discovered, never
  registered.

## Consequences

- No Python or Ansible needed to run labs; the runner image is small.
- `labs render` / `labs export` produce plain manifests for GitOps (Argo CD,
  ACM) or for reading.
- An Ansible wrapper (for example for Red Hat Demo Platform or AAP job
  templates) can be added later by reading the same `lab.yml` and rendered
  output; it would not change the lab format.
