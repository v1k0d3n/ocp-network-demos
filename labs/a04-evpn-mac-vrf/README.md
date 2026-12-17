# a04 - Stretch a VM network over EVPN (MAC-VRF): purple-net

**Catalog:** A-04 (join an EVPN fabric, layer 2) · **Topology:** SNO or more (bare metal) · **Fabric:** evpn · **OpenShift:** 4.22+

## The ask
**Persona:** network administrator (with the virtualization administrator)
> "We're moving VMs off the hypervisor in waves. For weeks, some VMs will be on
> the old platform and some on OpenShift, and they all have to stay on the
> same subnet: same IPs, same MACs, no firewall or DNS changes. Our data center
> already runs an EVPN-VXLAN fabric. Can OpenShift just join it?"

## Equivalent on an on-premises hypervisor
An SDN edge bridging an overlay segment onto a physical VLAN, or a hardware
VTEP stretching a VLAN between sites. Here each OpenShift node is itself a
VTEP on the fabric.

## What this lab builds

```mermaid
flowchart LR
  subgraph OCP["OpenShift node (VTEP: node address)"]
    direction TB
    subgraph NS["namespace A04_NAMESPACE"]
      vm["VM A04_VM_NAME<br/>OVN-assigned IP"]
      client["test pod"]
    end
    net[["CUDN A04_NETWORK<br/>Layer2 primary · transport EVPN<br/>MAC-VRF: VNI A04_VNI, RT A04_ROUTE_TARGET"]]
    frr["FRR-K8s<br/>AS CLUSTER_BGP_ASN"]
    vm --- net
    client --- net
  end
  subgraph R["fabric router (Linux + FRR)"]
    rfrr["FRR<br/>AS CLUSTER_ROUTER_BGP_ASN"]
    br["bridge br-purple + vx-purple<br/>(VNI A04_VNI)"]
    ext["test host (netns purple-ext)<br/>A04_EXTERNAL_IP"]
    br --- ext
  end
  frr <== "one BGP session, l2vpn evpn<br/>(MAC/IP + IMET routes)" ==> rfrr
  net <-. "VXLAN, UDP 4789" .-> br
```

Names follow one convention, the network name (`A04_NETWORK`, default
`purple-net`): the CUDN, FRRConfiguration and RouteAdvertisements are named
after it, the VTEP is `<network>-vtep`, and every object carries the label
`network: <network>`, which is how the network selects its namespace and how
the RouteAdvertisements selects the network and the underlay session. The
router script names its devices after it too (`br-purple`, `vx-purple`, netns
`purple-ext`). For another color, set `A04_NETWORK=orange-net` and so on.

Three stages, then one check from each side:

| Stage | Objects | Why |
|---|---|---|
| `10-underlay` | `VTEP purple-net-vtep`, `FRRConfiguration purple-net` | Which node address is the VTEP, and the single default-VRF BGP session to the router |
| `20-network` | `Namespace`, `ClusterUserDefinedNetwork purple-net` (EVPN, MAC-VRF), `RouteAdvertisements purple-net` | The purple network, and the link between it and the underlay session |
| `30-workloads` | `VirtualMachine purple-vm-01`, `Pod client` | Something to stretch |

### What a packet sees

```mermaid
sequenceDiagram
  participant C as test pod (purple-net)
  participant N as node VTEP
  participant R as router VTEP
  participant H as test host (A04_EXTERNAL_IP)
  Note over N,R: control plane first: each side advertises its MACs/IPs<br/>as EVPN type-2 routes and its VTEP as a type-3 route
  C->>N: ARP / IP to A04_EXTERNAL_IP (same subnet, no gateway)
  N->>R: VXLAN VNI A04_VNI (outer: node IP to router IP)
  R->>H: plain Ethernet frame on br-purple
  H-->>R: reply
  R-->>N: VXLAN VNI A04_VNI
  N-->>C: reply
```

## Before you start

**Cluster (admin, once):**

- Bare metal, OpenShift 4.22 or later (EVPN for primary CUDNs is GA in 4.22).
- `components/frr-route-advertisements` (FRR-K8s plus route advertisements).
- Gateway config `routingViaHost: true` and `ipForwarding: Global` on the
  cluster Network operator (`verify.sh` checks it). This is a cluster-wide
  change; see "Configuring a gateway" in the OpenShift networking docs.
- OpenShift Virtualization.

**Fabric:** an EVPN-capable router reachable from the nodes. To use a Linux
host with FRR (a VM is fine), `router/evpn-peer.sh` sets it up from your
profile: a bridge and VXLAN device for the VNI, a test host in a network
namespace, and EVPN-only BGP neighbors for the nodes (run `router/base.sh apply`
first, so new neighbors aren't also activated for IPv4). With a hardware fabric,
configure the same VNI and route target on your leaf and skip the script.
No FRR host yet? [docs/fabric-router.md](../../docs/fabric-router.md) covers installing FRR on Fedora and `router/base.sh`.

**Profile (`envs/local.env`):**

| Variable | Default | Meaning |
|---|---|---|
| `A04_NETWORK` | `purple-net` | Network name; names the VTEP, FRRConfiguration and RouteAdvertisements, and their `network` label (15 characters at most) |
| `A04_NAMESPACE` | `lab-a04-purple` | Namespace for the workloads. With the scoped lab-runner token it must start with `lab-`; as cluster-admin any name works (for example `project-purple`) |
| `A04_VM_NAME` | `purple-vm-01` | The VM |
| `CLUSTER_BGP_ASN` / `CLUSTER_ROUTER_BGP_ASN` | profile | Cluster and router ASNs (shared). If another FRRConfiguration already has a default-VRF router on the nodes, use its ASN |
| `A04_ROUTER_ADDRESS` | required | Router's underlay address: BGP peer and its VTEP |
| `A04_VTEP_CIDR` | required | Contains exactly one IPv4 address per node; that address is the node's VTEP. On SNO, the node IP as a `/32` |
| `A04_SUBNET` | `198.51.100.0/24` | The stretched segment |
| `A04_RESERVED_SUBNET` | `198.51.100.240/28` | Never assigned by OVN; for hosts outside the cluster |
| `A04_EXTERNAL_IP` / `A04_EXTERNAL_MAC` | `198.51.100.241` / `02:00:00:00:04:f1` | Test host behind the router |
| `A04_VNI` | `300` | MAC-VRF VNI (unique on the fabric) |
| `A04_ROUTE_TARGET` | `64496:300` | MAC-VRF route target, the same on both sides |
| `A04_MTU` | `1400` | At most the underlay MTU minus 50 |
| `A04_VM_IMAGE` / `A04_TEST_IMAGE` | Fedora container disk / UBI 9 python-311 | VM and test pod images |
| `A04_NODE_ADDRESSES` | router script only | Nodes' underlay addresses, space separated |
| `A04_ROUTER_SSH` | optional | `user@host` for the router script and the router-side checks in `verify.sh` |

## Run it

```bash
bin/labs env a04-evpn-mac-vrf >> envs/local.env   # once: then fill in anything marked required
labs/a04-evpn-mac-vrf/router/evpn-peer.sh show    # review the router commands
labs/a04-evpn-mac-vrf/router/evpn-peer.sh apply   # router side
bin/labs deploy a04-evpn-mac-vrf                  # cluster side
bin/labs verify a04-evpn-mac-vrf
bin/labs learn a04-evpn-mac-vrf                   # guided walkthrough
labs/a04-evpn-mac-vrf/router/evpn-peer.sh status  # the router's view

bin/labs destroy a04-evpn-mac-vrf
labs/a04-evpn-mac-vrf/router/evpn-peer.sh remove  # also deletes the node neighbors: remove a03 first
```

`verify.sh` checks the cluster prerequisites, the VTEP, the underlay session,
the network, and traffic from the test pod to the host behind the router and
to the VM's web server. With
`A04_ROUTER_SSH` set it also checks that the router learned the VM's MAC over
EVPN and that the external host can reach the VM.

## Talking points

- **One session, many networks.** VRF-lite needs a VLAN interface and a BGP
  session per VRF. EVPN uses one MP-BGP session per node; every EVPN network
  rides on it, told apart by VNI and route target.
- **Same subnet, both sides.** The VM and the external host are layer-2
  neighbors: ARP works across the fabric, and the VM keeps its address and
  MAC. This is the long middle of a migration, when some VMs have moved and
  some haven't.
- **Chosen at creation.** `transport: EVPN` can't be added to an existing
  network; plan the network before the first VM lands on it.
- **Route targets, explicitly.** Left out, each side derives `<its ASN>:<VNI>`,
  which differs across an eBGP session.
- **Scale.** At most 4094 MAC-VRF plus IP-VRF instances per VTEP (one VXLAN
  device, VLAN-to-VNI mapping on a Linux bridge).

## Limits

- On a single node the VM can't live-migrate; this lab shows the stretched
  segment. With two or more nodes, `virtctl migrate` keeps the VM's IP and MAC
  and EVPN MAC mobility moves its route.
- Only Unmanaged VTEPs (4.22), IPv4 VTEP addresses, and UDP port 4789.
- On several nodes, or with redundant peers, put each node's VTEP address on a
  dummy interface (an NNCP) in a dedicated range instead of the node IP; see
  "BGP EVPN for user-defined networks" in the OpenShift docs. That's a node
  networking change, so it isn't part of this lab.
- Live migration between clusters over EVPN has a known issue in 4.22; present
  it as direction, not as a demo.
- The router script's kernel devices aren't persistent; run `apply` again after
  a router reboot. Its FRR changes are in the running config only.
