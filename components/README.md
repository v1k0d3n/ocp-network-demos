# Components

Shared, cluster-level building blocks that labs depend on. Components are
installed by a **cluster admin** (`labs bootstrap <component>...`), never by the
scoped lab-runner. Labs declare what they need in `lab.yml` (`requires:`).
Pre-flight checks required operators and bridge mappings, and lists required
components (it can't tell whether a component is installed).

| Component | What it installs | Notes |
|---|---|---|
| `kubernetes-nmstate` | Kubernetes NMState Operator subscription | Create the `NMState` instance after the operator is ready, plus the OVN bridge mapping Localnet labs need (see README) |
| `metallb` | MetalLB Operator subscription | Create the `MetalLB` instance after the operator is ready |
| `network-observability` | Network Observability Operator subscription | `FlowCollector` is created separately |
| `frr-route-advertisements` | Enables FRR-K8s and OVN-K route advertisements on the cluster network operator | Used by `c30`, `a03`, `a04`, `a05`. Changes cluster networking; read its README first |
| `openperouter` | OpenPERouter v0.3.0 (upstream), CRI-O manifest + privileged SCC binding | Used by `a05-srv6-l3vpn`; early upstream project; needs cluster-admin (`labs bootstrap openperouter`) |
| `fabric-router` | *(design stub)* FRR "ToR" router VM in `lab-fabric`, configured by cloud-init | Not implemented yet (no kustomization; `labs bootstrap` can't install it). Use an FRR host meanwhile: [docs/fabric-router.md](../docs/fabric-router.md) |

OpenShift Virtualization is assumed to be installed already on the target cluster.
