# a02-vrf-lite: Tenant networks in separate VRFs

## The ask
**Persona:** network administrator (with the platform administrator)

"Each tenant's VM network must stay in its own routing domain, all the way to
the data center routers. If two tenants are allowed to talk at all, that
traffic goes through our firewall, and we decide the direction."

EVPN isn't an option here (the fabric doesn't run it), but the routers already
do **VRF-lite**: one VRF per tenant, kept apart on the wire by one VLAN per
VRF, with a BGP session inside each VRF. OpenShift can join that design. Every
primary user-defined network already has its own VRF on the node; the lab
connects each of those VRFs to the router over its own VLAN.

## What it builds

```mermaid
flowchart LR
  subgraph node["OpenShift node · CLUSTER_BGP_ASN"]
    subgraph a["tenant A (red)"]
      avm["VMs NAME_A-vm-01/02<br/>pods NAME_A-pod-01/02"]
      avrf["VRF A02_NETWORK_A<br/>A02_SUBNET_A"]
      avm --- avrf
    end
    subgraph b["tenant B (blue)"]
      bvm["VMs NAME_B-vm-01/02<br/>pod NAME_B-pod-01"]
      bvrf["VRF A02_NETWORK_B<br/>A02_SUBNET_B"]
      bvm --- bvrf
    end
  end
  subgraph rtr["router · CLUSTER_ROUTER_BGP_ASN"]
    ra["VRF A"]
    rb["VRF B"]
  end
  fw["firewall (optional)<br/>decides A↔B"]
  avrf -- "VLAN A02_VLAN_A · BGP in VRF A" --- ra
  bvrf -- "VLAN A02_VLAN_B · BGP in VRF B" --- rb
  ra -. "default route" .- fw
  rb -. "default route" .- fw
```

| Stage | Creates | Why it's separate |
|---|---|---|
| `10-networks` | per tenant: namespace, `ClusterUserDefinedNetwork` (Layer2, primary, persistent IPs), `FRRConfiguration` (one BGP neighbor inside the tenant's VRF), `RouteAdvertisements` (`targetVRF: auto`) | The network must exist before anything can join its VRF: OVN-Kubernetes creates the VRF, named after the network |
| `20-vrf-links` | per tenant: a `NodeNetworkConfigurationPolicy` that creates `A02_PARENT_IFACE.<vlan>` with the node's link address and makes it a port of the tenant's VRF | The VRF must exist first; this is the step that connects it to the router |
| `30-workloads` | two VMs per tenant, two test pods in tenant A and one in tenant B | Workloads |

The objects follow the usual VRF-lite order: network per tenant, VLAN into
each VRF, one BGP peer per VRF, then advertise the network into its VRF. The
lab applies the BGP pieces with the network because the session simply waits
until the VLAN link exists.

### What a packet between tenants sees

```mermaid
sequenceDiagram
  participant B as blue-pod-01 (VRF B)
  participant N as node
  participant R as router
  participant F as firewall
  participant A as red-vm-01 (VRF A)
  B->>N: SYN to red-vm-01 (another tenant's subnet)
  Note over N: VRF B has no route to A02_SUBNET_A inside the cluster
  N->>R: VLAN A02_VLAN_B, VRF B (its default route)
  R->>F: VRF B's default route
  F->>R: blue → red allowed: back toward VRF A
  R->>N: VLAN A02_VLAN_A, VRF A
  N->>A: delivered
  Note over F: red → blue: the firewall drops it
```

Inside a tenant, traffic never leaves the Layer2 network. Between tenants there
is no path in the cluster at all: both VRFs live on the same node, but neither
has a route into the other. The router decides, and with a firewall behind it,
the firewall decides, per direction.

## Before you start
Run it as a cluster administrator: the lab creates NodeNetworkConfigurationPolicies
(node networking) and FRR-K8s objects in `openshift-frr-k8s`.

1. NMState installed (`components/kubernetes-nmstate`) and FRR-K8s with route
   advertisements enabled (`components/frr-route-advertisements`).
2. A router with one VRF, one VLAN interface and one BGP instance per tenant.
   For an FRR host, `router/vrf-lite.sh` sets that up (below). The VLANs must be
   trunked between `A02_PARENT_IFACE` on the node and the router.
3. To show a one-way policy between tenants, the router needs a path between
   its VRFs that crosses a firewall. With `A02_ROUTER_VIA_DEFAULT=yes`, the
   script gives each VRF the router's default-VRF routes (for example a default
   route to the firewall) and gives the default VRF each tenant's subnet. The
   firewall then sees tenant-to-tenant traffic and can allow one direction:

   | Order | Action | Source | Destination | On |
   |---|---|---|---|---|
   | 1 | pass | `A02_SUBNET_B` (blue) | `A02_SUBNET_A` (red) | the firewall interface facing the router, inbound, above any broader rule for these subnets |
   | 2 | block (log) | `A02_SUBNET_A` (red) | `A02_SUBNET_B` (blue) | same |

   Replies to blue's connections match the state created by rule 1, so they pass.

## Variables
Set these in `envs/local.env`. All defaults are documentation values.

| Variable | Default | Meaning |
|---|---|---|
| `A02_NETWORK_A` / `_B` | `lab-a02-red` / `lab-a02-blue` | Each tenant's network, also its VRF name on the node |
| `A02_NAMESPACE_A` / `_B` | `lab-a02-red` / `lab-a02-blue` | Each tenant's namespace |
| `A02_NAME_A` / `_B` | `red` / `blue` | Short names: VMs `<name>-vm-01/02`, pods `<name>-pod-0N`, label `tenant=<name>` |
| `A02_SUBNET_A` / `_B` | `198.51.100.0/24` / `203.0.113.0/24` | Each tenant's subnet |
| `A02_VLAN_A` / `_B` | `201` / `202` | Each tenant's VLAN to the router |
| `A02_NODE_LINK_A` / `_B` | `192.0.2.2` / `192.0.2.6` | The node's address on each VLAN |
| `A02_ROUTER_LINK_A` / `_B` | `192.0.2.1` / `192.0.2.5` | The router's address on each VLAN (the BGP neighbor) |
| `A02_LINK_PREFIX` | `30` | Prefix length of the links |
| `A02_LINK_MTU` | `1500` | MTU of the links |
| `A02_PARENT_IFACE` | `bond0` | Node interface that trunks both VLANs |
| `A02_NODE_NAME` | **required** | The node that holds the links |
| `A02_VM_PASSWORD` | **required** | Password of the VMs' `fedora` user (keep it in your profile only) |
| `A02_VM_IMAGE` / `A02_TEST_IMAGE` | Fedora container disk / UBI 9 minimal | Workload images |
| `A02_EXPECT_A_TO_B` / `A02_EXPECT_B_TO_A` | `blocked` / `blocked` | What verify expects between tenants: `open`, `blocked` or `skip` |
| `CLUSTER_BGP_ASN` / `CLUSTER_ROUTER_BGP_ASN` | profile | The node's and the router's ASNs |

`A02_ROUTER_*` variables are read only by the router script; see its header.
With `A02_ROUTER_SSH` set, verify also checks from the router that it learned
each subnet inside the right VRF.

## Run it
```bash
bin/labs env a02-vrf-lite >> envs/local.env   # once: then fill in anything marked required
labs/a02-vrf-lite/router/vrf-lite.sh show     # what the router script would add
labs/a02-vrf-lite/router/vrf-lite.sh apply    # skips anything the router already has
bin/labs plan a02-vrf-lite
bin/labs deploy a02-vrf-lite --step
bin/labs verify a02-vrf-lite
bin/labs learn a02-vrf-lite
bin/labs destroy a02-vrf-lite                 # also removes the VLAN links from the node
labs/a02-vrf-lite/router/vrf-lite.sh remove   # removes only what apply created
```

## Learn it
- `labs deploy --step` explains each stage as it lands.
- `labs learn a02-vrf-lite` walks through the VRFs, the links, the sessions,
  and the one-way policy, with predictions first.
- In the web console: **? (Help) > Quick Starts**, search for "a02".
- `labs topology a02-vrf-lite` shows each workload's interfaces.

## What to look at
```bash
oc get clusteruserdefinednetwork,routeadvertisements -l network
oc get nncp -l network
oc get bgpsessionstates -n openshift-frr-k8s
oc get vmi -A -l tenant
labs/a02-vrf-lite/router/vrf-lite.sh status
```

## Talking points
- **Isolation.** Each tenant is a separate VRF from the VM to the router: no
  shared routing table in the cluster, and nothing to misconfigure in a
  NetworkPolicy to leak between them.
- **Visibility.** Traffic between tenants is forced through one place you
  already operate (the firewall), so it shows up in its logs and rules, per
  direction.
- **Enforcement where the network team works.** The cluster doesn't decide
  red-to-blue; the firewall does. The same cluster objects give "isolated",
  "one-way" or "open" depending only on upstream policy.
- **Fabric fit.** Routers that already do VRF-lite need nothing new: a VLAN, a
  VRF and a BGP neighbor per tenant.
- **Scale.** One VLAN, one /30 and one BGP session per tenant per node. That's
  fine for a handful of tenants; for many, EVPN IP-VRF (a03) scales better.
- **Addresses stay put.** Persistent IPAM keeps each VM's address across
  restarts and live migration.

## Equivalent on an on-premises hypervisor
Tenant VRF gateways at the edge of an SDN overlay, with the distributed
firewall or an edge firewall between tenants.

## Limits
- Single node as written: each node needs its own link address per VLAN (one
  NNCP per node, or per-node addresses), and the router a neighbor per node.
- The node's VRF belongs to OVN-Kubernetes; the NNCP only adds the VLAN as a
  port of it (`controller: <network>`). After a node reboot, NetworkManager can
  try that port before OVN-Kubernetes has recreated the VRF, and the policy
  can report Degraded until nmstate retries. Verify checks that each VLAN
  interface is a port of the right VRF. If one isn't, make nmstate apply the
  policy again by changing its spec harmlessly, for example adding a
  `description` to the interface (`oc edit nncp <name>`), then check
  `oc get nncp` again.
- EgressIP can't be used on these networks (VRF-lite and EgressIP don't mix;
  see c33 for EgressIP on a Layer3 network).
- `labs destroy` sets the VLAN links to absent before deleting their policies,
  so the node is left as it was. The router side is separate: run the router
  script's `remove`.
