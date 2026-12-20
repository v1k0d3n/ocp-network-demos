# a01-bgp-route-advertisements: Routable VM networks with BGP

## The ask
**Persona:** network administrator

"Our VMs have routable addresses today. The data center reaches each one
directly, and firewall rules name them. If we move them to OpenShift, they
can't disappear behind NAT. And when they connect out, they need to come from
an address our firewall already knows."

OpenShift can advertise a cluster network to the data center routers over BGP,
the same way an SDN edge advertises its segments. The router then reaches each
VM and pod at its own address. EgressIPs give the network's outbound traffic a
fixed source address, and they're advertised on the same BGP session.

## What it builds

```mermaid
flowchart LR
  subgraph node["OpenShift node · CLUSTER_BGP_ASN"]
    vms["VMs NAME-vm-01/02<br/>pods NAME-pod-01/02<br/>on A01_NETWORK (A01_SUBNET)"]
    frr["FRR-K8s<br/>advertises the node's /A01_HOST_SUBNET slice<br/>and the EgressIP /32s"]
    vms --- frr
  end
  rtr["router A01_ROUTER_ADDRESS<br/>AS A01_ROUTER_ASN"]
  dc["data center clients<br/>and servers"]
  frr -- "BGP, default VRF" --- rtr
  rtr --- dc
  dc -. "inbound: to the VM's own address" .-> vms
  vms -. "outbound: from A01_EGRESS_IP_PODS / _VMS" .-> dc
```

| Stage | Creates | Why it's separate |
|---|---|---|
| `10-network` | namespace, `ClusterUserDefinedNetwork` (Layer3, primary), `FRRConfiguration` (the router as a neighbor), `RouteAdvertisements` (`PodNetwork` and `EgressIP`, default VRF) | The network and how it's advertised |
| `20-egress` | two `EgressIP`s: one for the network's pods, one for its VMs | Outbound source addresses, an addition you can leave out of the story |
| `30-workloads` | two VMs (each serves its name on port 8080) and two test pods | Workloads |

### Which way the packets go

```mermaid
sequenceDiagram
  participant C as client beyond the router
  participant R as router
  participant N as node
  participant V as NAME-vm-01
  participant E as server beyond the router
  C->>R: to the VM's own address
  Note over R: learned the node's slice over BGP
  R->>N: next hop: the node
  N->>V: delivered, source unchanged
  V->>N: new connection out
  Note over N: EgressIP: source becomes A01_EGRESS_IP_VMS
  N->>E: from A01_EGRESS_IP_VMS
```

## Before you start
Run it as a cluster administrator: the lab creates FRR-K8s objects in
`openshift-frr-k8s` and EgressIPs.

1. FRR-K8s with route advertisements enabled (`components/frr-route-advertisements`).
2. A router that peers with the nodes in its default VRF (AS `CLUSTER_BGP_ASN`)
   and accepts the network's prefixes and the EgressIP /32s. If MetalLB or
   another lab already peers with the same router, use the same ASNs: FRR-K8s
   merges them into one session.
3. Two free addresses on the nodes' own network for the EgressIPs, outside any
   DHCP pool.
4. Optional, for the outbound check: an HTTP server beyond the router that
   answers with the client's address. `labs/c33-egress-control/router/echo-server.sh`
   runs one; set `A01_ECHO_URL` to it.

## Variables
Set these in `envs/local.env`. All defaults are documentation values.

| Variable | Default | Meaning |
|---|---|---|
| `A01_NETWORK` | `lab-a01-green` | The network; also names its FRRConfiguration and RouteAdvertisements |
| `A01_NAMESPACE` | `lab-a01-green` | Namespace of the workloads |
| `A01_NAME` | `green` | Short name: VMs `<name>-vm-01/02`, pods `<name>-pod-01/02`, EgressIPs `<name>-egress-pods` / `-vms` |
| `A01_SUBNET` | `198.51.100.0/24` | The network's subnet |
| `A01_HOST_SUBNET` | `26` | Size of each node's slice, which is what gets advertised |
| `A01_ROUTER_ADDRESS` | **required** | The router's address in the default VRF |
| `A01_ROUTER_ASN` | **required** | The router's ASN |
| `A01_EGRESS_IP_PODS` / `_VMS` | **required** | EgressIPs for the network's pods and VMs |
| `A01_VM_PASSWORD` | **required** | Password of the VMs' `fedora` user (keep it in your profile only) |
| `A01_VM_IMAGE` / `A01_TEST_IMAGE` | Fedora container disk / UBI 9 minimal | Workload images |
| `A01_CLIENT_SSH` | empty | Where verify tests inbound from: `local` (this machine) or `user@host` beyond the router |
| `A01_ECHO_URL` | `none` | Echo server that verify and the walkthrough use to show each workload's source address; `none` skips it |
| `CLUSTER_BGP_ASN` | profile | The nodes' ASN |

## Run it
```bash
bin/labs env a01-bgp-route-advertisements >> envs/local.env   # once: then fill in anything marked required
bin/labs plan a01-bgp-route-advertisements
bin/labs deploy a01-bgp-route-advertisements --step
bin/labs verify a01-bgp-route-advertisements
bin/labs learn a01-bgp-route-advertisements
bin/labs destroy a01-bgp-route-advertisements
```

## Learn it
- `labs deploy --step` explains each stage as it lands.
- `labs learn a01-bgp-route-advertisements` shows what the node advertises,
  then follows a connection in from outside and one out, with predictions first.
- In the web console: **? (Help) > Quick Starts**, search for "a01".
- `labs topology a01-bgp-route-advertisements` shows each workload's interfaces.

## What to look at
```bash
oc get clusteruserdefinednetwork,routeadvertisements -l network=<A01_NETWORK>
oc get bgpsessionstates -n openshift-frr-k8s
oc get egressip -l network=<A01_NETWORK>
oc get vmi -n <A01_NAMESPACE>
```

## Talking points
- **No NAT.** The router reaches each VM at the address the VM has. Firewall
  rules, logs and monitoring see real workload addresses.
- **Same model as the SDN edge.** The cluster advertises its segments over BGP;
  the network team keeps routing policy on the routers.
- **Known outbound address.** EgressIPs give the network a fixed source address
  for outbound connections, separately for pods and VMs, advertised on the
  same session.
- **One session.** Route advertisements, EgressIPs and MetalLB VIPs (c30) to
  the same router share one BGP session per node.
- **Where to go next.** Keep tenants apart with a VRF each (a02), or join an
  EVPN fabric (a03).

## Equivalent on an on-premises hypervisor
An SDN edge router advertising tenant segments into the data center, with SNAT
to a fixed address for outbound traffic.

## Limits
- A Layer3 network gives a VM a new address when it restarts (the slice is per
  node). Use a Layer2 network with persistent IPs (as in a02) when addresses
  must survive restarts and migration.
- The router must accept the prefixes. Without an import policy that allows
  them, the session comes up but nothing is reachable.
- The EgressIPs must be free addresses on the nodes' network, outside any DHCP
  pool. Each is held by one node at a time; if that node goes away, OVN moves
  it to another node that can host it.
- The FRRConfiguration peers on every node (`nodeSelector: {}`). Every node
  needs the router as a reachable neighbor.
