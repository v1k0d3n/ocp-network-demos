# ocp-network-demos

Small, repeatable labs that show **what OpenShift networking can do today**,
and how to configure it, for administrators moving VMs off an existing
on-premises hypervisor and for anyone learning OpenShift Virtualization
networking.

Each lab answers one question an administrator, developer or user asks ("I need my VMs on my existing VLANs",
"I need tenant isolation", "I want BGP for my workloads"), deploys in minutes,
verifies itself, and cleans up after itself. Most labs run on a single-node
OpenShift (SNO) cluster with OpenShift Virtualization.

**[docs/patterns.md](docs/patterns.md)** is the running list of every
networking pattern for virtualization that the labs cover or plan to cover,
with the variables each one needs to run in your environment.

## Principles

- **Red Hat-native only.** OVN-Kubernetes, NMState, MetalLB, FRR-K8s, OpenShift
  Virtualization, Network Observability. No third-party CNIs.
- **SNO first.** Labs that need more nodes or special hardware say so up front.
- **Readable YAML.** Every lab is plain Kustomize. `labs render <lab>` shows
  exactly what will be applied.
- **Modular.** A lab is one folder. Adding one never requires editing anything
  else; menus and lists discover it automatically.
- **Portable.** Everything cluster-specific lives in an environment profile
  that is never committed.
- **Public-safe.** No secrets and no details from anyone's lab, ever. See
  [CONTRIBUTING.md](CONTRIBUTING.md).

## Quick start

Requirements: `oc` and [`yq` v4](https://github.com/mikefarah/yq). Optional:
`just`, `gum` (nicer menus), `podman` (to use the runner image instead).

```bash
cp envs/example.env envs/local.env    # then edit for your cluster
bin/labs doctor                       # check tools and cluster access
bin/labs list
bin/labs inventory                    # what networking is already on the cluster, and who owns it
bin/labs info c21-udn-tenant-isolation
bin/labs plan c21-udn-tenant-isolation  # create / update / CONFLICT per object
bin/labs deploy c21-udn-tenant-isolation
bin/labs verify c21-udn-tenant-isolation
bin/labs learn c21-udn-tenant-isolation    # guided walkthrough: predict, run, notice
bin/labs destroy c21-udn-tenant-isolation
```

The framework never adopts, overwrites or deletes something it didn't create.
`deploy` refuses to run if any object it would apply already exists without
that lab's `ocp-network-demos/lab` label, and `destroy` only deletes objects
carrying it. Existing hand-built labs on a cluster are safe either way.

Labs teach as well as deploy: each stage explains what it built (`deploy --step`
pauses between stages), `labs topology <lab>` shows live networks and
interfaces, `labs learn <lab>` is a guided walkthrough, and labs can ship an
OpenShift console QuickStart (? > Quick Starts in the web console).

Or run `bin/labs` with no arguments for the interactive menu. With `just`
installed, `just list`, `just deploy <lab>`, etc. do the same things.

## Running with least privilege

A cluster admin runs the bootstrap once. It creates a `lab-runner`
ServiceAccount whose RBAC and admission policy confine it to lab-owned
objects in `lab-*` namespaces:

```bash
bin/labs bootstrap          # as cluster-admin
bin/labs token 8h           # writes a scoped token to ~/.config/ocp-network-demos/
```

Users then run labs with that token, either locally or with the runner image
(see [docs/architecture.md](docs/architecture.md)).

## Repository layout

```
bin/labs                 menu + CLI (everything else is optional)
lib/                     shared shell helpers (render, pre-flight, verify)
labs/<id>/               one folder per lab - see docs/lab-contract.md
labs/_template/          starting point for new labs (labs new <id>)
envs/example.env         documentation-only profile; your profiles are git-ignored
bootstrap/               ADMIN: lab-system namespace, scoped RBAC, admission guardrail
components/              ADMIN: operators and shared lab infrastructure
docs/                    patterns (the lab roadmap), architecture, lab contract, decisions
hack/                    repository checks (public safety, patterns index)
Containerfile            lab-runner image with all labs and tools
```

## Status

Early scaffold. The framework, guardrails, and the first lab
(`c21-udn-tenant-isolation`) are in place; the in-cluster router fabric
(`components/fabric-router`) is a design stub. Until then, labs that need an
external router use an FRR host you install; see
[docs/fabric-router.md](docs/fabric-router.md).
