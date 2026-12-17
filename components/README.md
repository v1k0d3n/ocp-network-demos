# Components

Shared, cluster-level building blocks that labs depend on. Components are
installed by a **cluster admin** (`labs bootstrap <component>...`), never by the
scoped lab-runner. Labs declare what they need in `lab.yml` (`requires:`), and
pre-flight reports anything missing.

| Component | What it installs | Notes |
|---|---|---|
| `kubernetes-nmstate` | Kubernetes NMState Operator subscription | Create the `NMState` instance after the operator is ready (see README) |
| `metallb` | MetalLB Operator subscription | Create the `MetalLB` instance after the operator is ready |
| `network-observability` | Network Observability Operator subscription | `FlowCollector` is created separately |
| `frr-route-advertisements` | Enables FRR-K8s and OVN-K route advertisements on the cluster network operator | Changes cluster networking; read its README first |
| `openperouter` | OpenPERouter v0.3.0 (upstream), CRI-O manifest + privileged SCC binding | Used by `a05-srv6-l3vpn`; early upstream project |
| `fabric-router` | *(design stub)* FRR "ToR" router VM in `lab-fabric`, configured by cloud-init | Not implemented yet |

OpenShift Virtualization is assumed to be installed already on the target cluster.
