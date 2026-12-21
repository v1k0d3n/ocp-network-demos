# ocp-network-demos

Small, repeatable labs that show **what OpenShift networking can do today**
and how to configure it. They're for administrators moving VMs off an
on-premises hypervisor, and for anyone learning OpenShift Virtualization
networking.

Each lab answers one question an administrator asks ("I need my VMs on my
existing VLANs", "I need tenant isolation", "I want BGP for my workloads"). A
lab deploys in minutes, checks its own result and cleans up after itself. Most
labs run on a single-node OpenShift (SNO) cluster.

## Labs

Start with a lab that needs no fabric, then move down the list. Each link
opens the lab's README: what it builds, what it needs and how to run it.

| Lab | What it shows | Needs beyond the cluster | Status |
|---|---|---|---|
| [`c21-udn-tenant-isolation`](labs/c21-udn-tenant-isolation/) | Tenant isolation with overlapping subnets | nothing | available |
| [`c06-l2-private-network`](labs/c06-l2-private-network/) | A private VM segment shared by two namespaces, with no uplink | OpenShift Virtualization | available |
| [`c33-egress-control`](labs/c33-egress-control/) | A fixed egress source IP per namespace and a destination allowlist | OpenShift Virtualization, an echo host outside the cluster | available |
| [`c02-localnet-vlan`](labs/c02-localnet-vlan/) | A VM on an existing VLAN (Localnet) | a trunked VLAN, OpenShift Virtualization | available |
| [`c04-linux-bridge-vlan`](labs/c04-linux-bridge-vlan/) | VMs on an existing VLAN through a Linux bridge, with port isolation | a trunked VLAN on a spare NIC (or an existing Linux bridge), OpenShift Virtualization | available |
| [`a01-bgp-route-advertisements`](labs/a01-bgp-route-advertisements/) | A routable VM network over BGP, no NAT, with fixed egress addresses | a BGP router that accepts the prefixes | available |
| [`a02-vrf-lite`](labs/a02-vrf-lite/) | Tenant networks in separate VRFs, with a firewall deciding between them | an [FRR router](docs/fabric-router.md) with a VLAN per tenant | available |
| [`c30-metallb-bgp`](labs/c30-metallb-bgp/) | LoadBalancer VIPs and a routed VM network over BGP | an [FRR router](docs/fabric-router.md), MetalLB | available |
| [`a04-evpn-mac-vrf`](labs/a04-evpn-mac-vrf/) | A VM network stretched over EVPN (MAC-VRF) | an [FRR router](docs/fabric-router.md) with EVPN, OpenShift 4.22+ | available |
| [`a03-evpn-ip-vrf`](labs/a03-evpn-ip-vrf/) | Routed tenants joined to an EVPN fabric (IP-VRF) | as a04, deployed after it | available |
| [`a05-srv6-l3vpn`](labs/a05-srv6-l3vpn/) | A CNF network carried over SRv6 by OpenPERouter | an [FRR router](docs/fabric-router.md) with SRv6, cluster-admin | available |

More are planned. **[docs/patterns.md](docs/patterns.md)** is the roadmap:
every pattern the labs cover or will cover, with its status and the variables
it needs.

## Get started

**1. Install the tools.** You need `oc`, logged in to your cluster, and
[`yq` v4](https://github.com/mikefarah/yq). `just` and `gum` are optional
extras (shortcuts and nicer menus).

**2. Create your environment profile.** It holds every value that's specific
to your cluster and is never committed:

```bash
cp envs/example.env envs/local.env
bin/labs doctor                       # checks your tools and cluster access
```

**3. Add the variables for the lab you picked.** `labs env` prints them with
their defaults. Append them to your profile, then fill in anything marked
required:

```bash
bin/labs env c21-udn-tenant-isolation >> envs/local.env
```

**4. Run it:**

```bash
bin/labs plan    c21-udn-tenant-isolation   # what would change; flags any CONFLICT
bin/labs deploy  c21-udn-tenant-isolation   # add --step to pause and explain each stage
bin/labs verify  c21-udn-tenant-isolation   # the lab checks its own result
bin/labs learn   c21-udn-tenant-isolation   # guided walkthrough: predict, run, notice
bin/labs destroy c21-udn-tenant-isolation   # removes only what the lab created
```

Run `bin/labs` with no arguments for an interactive menu. With `just`
installed, `just deploy <lab>` and so on do the same things.

Labs with a fabric router have one more step: the lab's README tells you to
run its `router/` script on your FRR host before you deploy. See
[docs/fabric-router.md](docs/fabric-router.md) for how to set up that host.

### Safe on a shared cluster

The framework never adopts, overwrites or deletes anything it didn't create.
`deploy` stops if an object it would apply already exists without the lab's
`ocp-network-demos/lab` label. `destroy` deletes only objects that carry that
label. `bin/labs inventory` shows the networking already on the cluster and
who owns it.

## Command reference

| Command | What it does |
|---|---|
| `labs list` | List the labs |
| `labs info <lab>` | What the lab is, its variables, and what it will create |
| `labs env <lab>` | Print the lab's profile variables, ready to append to `envs/local.env` |
| `labs render <lab>` | Print the exact manifests (nothing is applied) |
| `labs plan <lab>` | Show create / update / CONFLICT for each object |
| `labs deploy <lab> [--step]` | Pre-flight checks, then apply stage by stage |
| `labs verify <lab>` | Run the lab's checks |
| `labs learn <lab>` | Guided walkthrough of a deployed lab |
| `labs topology <lab>` | Live view of the lab's networks, pods and interfaces |
| `labs status <lab>` | The lab's objects on the cluster |
| `labs destroy <lab>` | Delete the lab's own objects |
| `labs inventory` | Networking objects on the cluster, and who owns them |
| `labs doctor` | Check local tools and cluster access |

`bin/labs --help` lists the rest: `export` for GitOps, `new` for authors,
`bootstrap` and `token` for admins.

## Going further

- **Least privilege.** A cluster admin runs `bin/labs bootstrap` once. It
  creates a `lab-runner` ServiceAccount confined to lab-owned objects in
  `lab-*` namespaces. `bin/labs token 8h` then mints a scoped token, and users
  run labs with it locally or from the runner image (`Containerfile`). See
  [docs/architecture.md](docs/architecture.md).
- **Writing a lab.** `bin/labs new <id>` copies `labs/_template`. The rules
  are in [docs/lab-contract.md](docs/lab-contract.md) and
  [CONTRIBUTING.md](CONTRIBUTING.md).
- **Environment profiles.** [envs/README.md](envs/README.md) covers the
  shared `CLUSTER_*` variables and how to keep several profiles.

## Principles

- **Red Hat-native only.** OVN-Kubernetes, NMState, MetalLB, FRR-K8s, OpenShift
  Virtualization and Network Observability. No third-party CNIs.
- **SNO first.** Labs that need more nodes or special hardware say so up front.
- **Readable YAML.** Every lab is plain Kustomize, and `labs render` shows
  exactly what will be applied.
- **Modular.** A lab is one folder. Menus and lists discover it automatically.
- **Portable.** Everything cluster-specific lives in your profile.
- **Public-safe.** No secrets and no details from anyone's lab, ever (see
  [CONTRIBUTING.md](CONTRIBUTING.md)).

## Repository layout

```
bin/labs            menu + CLI (everything else is optional)
labs/<id>/          one folder per lab (docs/lab-contract.md)
labs/<id>/router/   optional: that lab's part of an FRR fabric router
labs/_template/     starting point for new labs
envs/               example.env; your own profiles are git-ignored
router/base.sh      prepares an FRR host as the fabric router
lib/                shared shell helpers
bootstrap/          ADMIN: scoped RBAC and admission guardrail
components/         ADMIN: operators and shared lab infrastructure
docs/               roadmap (patterns), architecture, lab contract, decisions
hack/               repository checks
Containerfile       lab-runner image
```

## License

Apache License 2.0. See [LICENSE](LICENSE).
