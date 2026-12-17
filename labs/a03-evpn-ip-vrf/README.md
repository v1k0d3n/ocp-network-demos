# a03 - Routed tenants over EVPN (IP-VRF): cyan-net and pink-net

**Catalog:** A-03 (join an EVPN fabric, layer 3) · **Topology:** SNO or more (bare metal) · **Fabric:** evpn · **OpenShift:** 4.22+

## The ask
**Persona:** network administrator
> "Every tenant needs its own routed network that the data center can reach
> directly: no NAT, and no overlap leaking between tenants. VRF-lite worked for
> two tenants, but a VLAN and a BGP session per tenant per node won't scale to
> fifty. Our fabric already does EVPN with an L3VNI per tenant VRF. Can
> OpenShift plug in the same way?"

## Equivalent on an on-premises hypervisor
Per-tenant routers in an SDN, connected to the physical network through the
data center's existing VRFs, here with each node acting as a PE of the
fabric's EVPN IP-VRFs.

## What this lab builds

```mermaid
flowchart LR
  subgraph OCP["OpenShift node (VTEP A03_VTEP)"]
    direction TB
    subgraph NSA["namespace A03_NAMESPACE_A"]
      vm["VM A03_VM_NAME"]
      ca["test pod"]
    end
    subgraph NSB["namespace A03_NAMESPACE_B"]
      cb["test pod"]
    end
    neta[["CUDN A03_NETWORK_A<br/>Layer3 primary · EVPN<br/>IP-VRF: L3VNI A03_VNI_A"]]
    netb[["CUDN A03_NETWORK_B<br/>Layer3 primary · EVPN<br/>IP-VRF: L3VNI A03_VNI_B"]]
    frr["FRR-K8s<br/>AS CLUSTER_BGP_ASN"]
    vm --- neta
    ca --- neta
    cb --- netb
  end
  subgraph R["fabric router (Linux + FRR)"]
    rfrr["FRR<br/>AS CLUSTER_ROUTER_BGP_ASN"]
    vrfa["VRF cyan-net<br/>br-cyan + vx-cyan (L3VNI A03_VNI_A)"]
    vrfb["VRF pink-net<br/>br-pink + vx-pink (L3VNI A03_VNI_B)"]
    exta["test host A03_EXTERNAL_A_IP"]
    extb["test host A03_EXTERNAL_B_IP"]
    vrfa --- exta
    vrfb --- extb
  end
  frr <== "ONE BGP session, l2vpn evpn<br/>type-5 routes, one RT per tenant" ==> rfrr
  neta <-. "VXLAN VNI A03_VNI_A" .-> vrfa
  netb <-. "VXLAN VNI A03_VNI_B" .-> vrfb
```

Names follow the color convention: each tenant's CUDN, FRRConfiguration,
RouteAdvertisements and namespace label are its network name (`cyan-net`,
`pink-net`), and the router names its VRF the same and its devices after the
color (`br-cyan`, `vx-cyan`, netns `cyan-ext`).

| Stage | Objects | Why |
|---|---|---|
| `10-underlay` | `FRRConfiguration cyan-net`, `FRRConfiguration pink-net` | The same default-VRF neighbor twice; FRR-K8s merges them into one session |
| `20-networks` | per tenant: `Namespace`, `ClusterUserDefinedNetwork` (Layer3, EVPN, IP-VRF), `RouteAdvertisements` | The tenant networks, each its own VRF and L3VNI |
| `30-workloads` | `VirtualMachine cyan-vm-01`, a `client` pod per tenant | Something to route to |

### What a packet sees

```mermaid
sequenceDiagram
  participant C as test pod (cyan-net)
  participant N as node (VRF cyan-net)
  participant R as router (VRF cyan-net)
  participant H as test host (A03_EXTERNAL_A_IP)
  Note over N,R: control plane first: the node advertises its slice of<br/>A03_SUBNET_A, the router its external subnet,<br/>as EVPN type-5 routes with RT A03_ROUTE_TARGET_A
  C->>N: IP to A03_EXTERNAL_A_IP (routed: default gateway)
  N->>R: VXLAN VNI A03_VNI_A, inner MAC = router's MAC (from the type-5 route)
  R->>H: routed in VRF cyan-net
  H-->>R: reply
  R-->>N: VXLAN VNI A03_VNI_A
  N-->>C: reply
```

## Before you start

**Cluster (admin, once):** the same as a04: bare metal, OpenShift 4.22+,
`components/frr-route-advertisements`, gateway `routingViaHost: true` and
`ipForwarding: Global`, and OpenShift Virtualization.

**A VTEP.** A node has one VTEP, shared by every EVPN network (a second VTEP
on the same address would collide on UDP 4789). This lab uses an existing,
accepted VTEP named by `A03_VTEP`: deploy a04 first and set
`A03_VTEP=<a04 network>-vtep`, or create one:

```yaml
apiVersion: k8s.ovn.org/v1
kind: VTEP
metadata:
  name: evpn-vtep
spec:
  mode: Unmanaged
  cidrs: ["<one address per node, e.g. the node IP/32>"]
```

Don't destroy whatever owns the VTEP while this lab is deployed. On the router,
don't run a04's `router/evpn-peer.sh remove` while this lab is deployed either:
it deletes the EVPN neighbors the two labs share.

**Fabric:** an EVPN router with an L3VNI per tenant (no FRR host yet? see [docs/fabric-router.md](../../docs/fabric-router.md)). For a Linux host with FRR,
`router/evpn-ip-vrf.sh` builds both tenants from your profile: a VRF (table =
L3VNI), a bridge and VXLAN device for the L3VNI, a test host with a small web
server on its own external subnet, and a `router bgp <asn> vrf <tenant>` that
redistributes that subnet and advertises it as type-5 routes. It also makes
sure the nodes are EVPN neighbors in the default VRF.

**Profile (`envs/local.env`):**

| Variable | Default | Meaning |
|---|---|---|
| `A03_VTEP` | required | Name of the existing VTEP |
| `A03_ROUTER_ADDRESS` | required | Router's underlay address: BGP peer and its VTEP |
| `A03_NETWORK_A` / `A03_NETWORK_B` | `cyan-net` / `pink-net` | Tenant network names (15 characters at most) |
| `A03_NAMESPACE_A` / `A03_NAMESPACE_B` | `lab-a03-cyan` / `lab-a03-pink` | Namespaces (as cluster-admin, any name, e.g. `project-cyan`) |
| `A03_VM_NAME` | `cyan-vm-01` | Tenant A's VM |
| `A03_SUBNET_A` / `A03_SUBNET_B` | `198.51.100.0/24` / `203.0.113.0/24` | Tenant cluster subnets |
| `A03_HOST_SUBNET` | `26` | Each node's slice of a tenant subnet |
| `A03_VNI_A` / `A03_VNI_B` | `30040` / `30042` | L3VNIs (unique on the fabric; also the router's VRF table numbers) |
| `A03_ROUTE_TARGET_A` / `_B` | `64496:30040` / `64496:30042` | Route targets, the same on both sides |
| `A03_EXTERNAL_A_ROUTER` / `A03_EXTERNAL_A_IP` | `192.0.2.1/26` / `192.0.2.10` | Tenant A's external subnet behind the router, and its test host |
| `A03_EXTERNAL_B_ROUTER` / `A03_EXTERNAL_B_IP` | `192.0.2.65/26` / `192.0.2.74` | The same for tenant B |
| `A03_MTU` | `1400` | At most the underlay MTU minus 50 |
| `A03_VM_IMAGE` / `A03_TEST_IMAGE` | Fedora container disk / UBI 9 python-311 | VM and test pod images |
| `A03_NODE_ADDRESSES` | router script only | Nodes' underlay addresses, space separated |
| `A03_ROUTER_SSH` | optional | `user@host` for the router script and router-side checks |

## Run it

```bash
bin/labs env a03-evpn-ip-vrf >> envs/local.env   # once: then fill in anything marked required
labs/a03-evpn-ip-vrf/router/evpn-ip-vrf.sh show    # review the router commands
labs/a03-evpn-ip-vrf/router/evpn-ip-vrf.sh apply   # router side
bin/labs deploy a03-evpn-ip-vrf                    # cluster side
bin/labs verify a03-evpn-ip-vrf
bin/labs learn a03-evpn-ip-vrf
labs/a03-evpn-ip-vrf/router/evpn-ip-vrf.sh status  # type-5 routes, tenant tables

bin/labs destroy a03-evpn-ip-vrf
labs/a03-evpn-ip-vrf/router/evpn-ip-vrf.sh remove
```

`verify.sh` checks the prerequisites, that there is exactly one
(default-VRF) session per node to the router, both networks, each tenant
reaching its own external host, and neither reaching the other's. With
`A03_ROUTER_SSH` it also checks the router's type-5 routes and reaches the VM
from tenant A's external host (and not from tenant B's).

## Talking points

- **One session for every tenant.** Two tenants here, fifty in production:
  still one BGP session per node. Each tenant is an L3VNI and a route target,
  not a VLAN and a session (compare VRF-lite, a02).
- **Routed, not stretched.** Layer3 gives each node its own slice of the
  subnet and advertises it as a type-5 route. Nothing about layer 2 leaves the
  node; use a MAC-VRF (a04) when a segment must stretch.
- **Isolation end to end.** The cluster VRF and the router VRF are joined only
  by the route target. A tenant has no route to another tenant's prefixes, on
  either side.
- **No NAT.** The external host sees the pod's and VM's own addresses.
- **Chosen at creation.** EVPN can't be added to an existing network.

## Limits

- No EgressIP, Egress Service, IPsec, or multiple external gateways on EVPN
  networks; IP-VRF multicast isn't supported. LoadBalancer, NodePort and
  external IPs aren't advertised to the fabric.
- On a single node each tenant has one host subnet; with more nodes each node
  advertises its own slice.
- At most 4094 MAC-VRF plus IP-VRF instances per VTEP.
- The router script's devices and test web servers aren't persistent; run
  `apply` again after a router reboot. FRR changes are in the running config.
