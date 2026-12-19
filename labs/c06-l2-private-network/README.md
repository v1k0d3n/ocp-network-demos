# c06-l2-private-network: Private VM network with no uplink

**Catalog:** C-06 · **Topology:** SNO · **Fabric:** none

## The ask
**Persona:** administrator, developer

> "My app tier and my database tier talk on a private segment that nobody else
> can see. Today it's a virtual switch with no uplink. I don't want to open a
> ticket with the network team for that."

## Equivalent on an on-premises hypervisor
An internal-only virtual switch (or a segment on a distributed virtual switch
with no physical uplink): VMs on it reach each other, and nothing else reaches
them.

## What this lab builds

One `ClusterUserDefinedNetwork` with topology **Layer2** and role
**Secondary**, offered to two namespaces. A VM in each namespace attaches to it
as a second NIC; the first NIC stays on the cluster network and keeps the
default route.

```mermaid
flowchart LR
  subgraph A["namespace C06_NAMESPACE_A"]
    vm1["VM C06_VM1_NAME<br/>web :8080 on its private address"]
    client(["pod client<br/>private0"])
  end
  subgraph B["namespace C06_NAMESPACE_B"]
    vm2["VM C06_VM2_NAME<br/>web :8080 on its private address"]
    outsider(["pod outsider<br/>eth0 only"])
  end
  seg[["C06_NETWORK · Layer2 secondary · 192.0.2.0/24<br/>no router · no gateway · no uplink"]]
  cluster[("cluster network<br/>(default NIC of every workload)")]
  vm1 -- "NIC 2: private" --- seg
  vm2 -- "NIC 2: private" --- seg
  client --- seg
  vm1 -. "NIC 1: default" .- cluster
  vm2 -. "NIC 1: default" .- cluster
  outsider -.- cluster
  outsider -. "192.0.2.x: no path" .-x seg
```

| Stage | Creates | Why it's separate |
|---|---|---|
| `10-network` | namespaces `C06_NAMESPACE_A` and `C06_NAMESPACE_B` (label `network=C06_NETWORK`), `ClusterUserDefinedNetwork` `C06_NETWORK` (Layer2, Secondary, subnet `C06_PRIVATE_SUBNET`, IPAM lifecycle Persistent) | The network, and the NetworkAttachmentDefinition OVN-Kubernetes generates in each namespace, must exist before anything attaches |
| `20-workloads` | VM `C06_VM1_NAME` in A, VM `C06_VM2_NAME` in B (two NICs each, a web server on the private address), pod `client` in A (attached), pod `outsider` in B (not attached) | Workloads |

Nobody configures an address inside the VMs: OVN-Kubernetes allocates one from
`C06_PRIVATE_SUBNET`, and KubeVirt hands it to the guest by DHCP on the bridged
NIC. The `Persistent` IPAM lifecycle stores it in an `IPAMClaim`, so the VM
keeps it across restarts and live migration.

The VMs' web server answers on the private address only:

| Path | Answer |
|---|---|
| `/` | the VM's name |
| `/routes` | the VM's IPv4 routing table |
| `/ping/<ip>` | the VM pings `<ip>`: `reachable` or `unreachable` |
| `/fetch/<ip>` | the VM fetches `http://<ip>:8080/` and returns the page |

`/ping` and `/fetch` make the VM itself originate traffic, so the client pod
can test VM-to-VM paths without logging in to a guest.

### What a packet sees

```mermaid
sequenceDiagram
  participant C as pod client<br/>(private0)
  participant V1 as VM C06_VM1_NAME<br/>(namespace A)
  participant S as OVN logical switch<br/>C06_NETWORK
  participant V2 as VM C06_VM2_NAME<br/>(namespace B)
  participant O as pod outsider<br/>(eth0 only)
  C->>V1: GET /fetch/VM2-address
  V1->>S: GET http://VM2-address:8080/ (out of its private NIC)
  S->>V2: switched on the same segment
  V2-->>V1: "C06_VM2_NAME"
  V1-->>C: "C06_VM2_NAME"
  O->>O: GET http://VM2-address:8080/
  Note over O: No interface or route for 192.0.2.0/24<br/>on the cluster network. Times out.
```

## Requirements
- OpenShift 4.18 or later with OVN-Kubernetes, and OpenShift Virtualization.
  Works on a single node; on several nodes the same segment spans them
  (Geneve between nodes), still with no switch configuration.
- No fabric, no node network changes, no bridge mapping.
- Run with a scoped lab-runner token, the namespaces must start with `lab-`
  (the defaults do). With cluster-admin, any names work.

## Variables
Set these in `envs/local.env`. All defaults are documentation values.

| Variable | Default | Meaning |
|---|---|---|
| `C06_NETWORK` | `lab-c06-private` | Network name; also the NetworkAttachmentDefinition name and the `network` label that selects the namespaces |
| `C06_NAMESPACE_A` / `C06_NAMESPACE_B` | `lab-c06-app` / `lab-c06-db` | The two namespaces on the segment |
| `C06_VM1_NAME` / `C06_VM2_NAME` | `lab-c06-vm-01` / `lab-c06-vm-02` | The VM in each namespace |
| `C06_PRIVATE_SUBNET` | `192.0.2.0/24` | Subnet of the segment. Never routed, so it may overlap any other network |
| `C06_MTU` | `1400` | MTU of the segment |
| `C06_VM_IMAGE` | `quay.io/containerdisks/fedora:latest` | VM disk (needs NetworkManager, iproute and python3) |
| `C06_TEST_IMAGE` | UBI 9 python | Test pod image (needs python3 and curl) |

## Run it
```bash
bin/labs env c06-l2-private-network >> envs/local.env   # once: then adjust names if you like
bin/labs info c06-l2-private-network     # what will be created
bin/labs deploy c06-l2-private-network
bin/labs verify c06-l2-private-network
bin/labs destroy c06-l2-private-network
```

## Learn it

```bash
bin/labs deploy c06-l2-private-network --step  # pause after each stage, with an explanation
bin/labs topology c06-l2-private-network       # live networks, pods and interfaces
bin/labs learn c06-l2-private-network          # 7-step guided walkthrough: predict, run, notice
```

In the web console: **? (Help) > Quick Starts**, search for "c06".

## What to look at
```bash
oc get clusteruserdefinednetwork lab-c06-private -o yaml
oc get network-attachment-definitions -A --field-selector metadata.name=lab-c06-private
oc get vmi -n lab-c06-app -o custom-columns='VM:.metadata.name,NIC:.status.interfaces[*].name,IP:.status.interfaces[*].ipAddress'
oc get ipamclaims -n lab-c06-app
oc exec -n lab-c06-app client -- curl -s http://<VM1 private address>:8080/fetch/<VM2 private address>
```

## Talking points
- A private segment is one object. No VLAN to allocate, no trunk, no bridge
  mapping, no ticket: OVN builds a logical switch, and on several nodes
  tunnels it between them.
- The network is cluster-scoped but offered per namespace (by label), so two
  teams or two app tiers can share a segment without sharing a namespace.
- Being in a selected namespace isn't enough: a workload joins the segment only
  if it asks for it (a VM's `multus` network, a pod's network annotation).
- A secondary Layer2 network has no router. Nothing routes to or from the
  subnet, so it can reuse any range.
- IPAM is optional. With it (as here), VMs get addresses by DHCP and keep them
  across live migration; with `ipam.mode: Disabled` the guests bring their own,
  and IP port security is off.

## Limitations and gotchas
- On a single node the two VMs are switched inside OVS; on several nodes the
  same traffic crosses the Geneve overlay, so set `C06_MTU` to fit under the
  cluster network's MTU (the default 1400 does).
- KubeVirt answers the guest's DHCP request with the allocated address and no
  gateway. Guests with static configuration must use the allocated address,
  because IP port security drops anything else.
- KubeVirt limits inline cloud-init `userData` to 2048 bytes; the web server
  is kept compact for that reason (larger scripts belong in a Secret,
  `userDataSecretRef`).
- `ClusterUserDefinedNetwork` specs can't be changed after creation; delete and
  recreate (destroy and deploy) to change the subnet or MTU.

## References
- OpenShift Container Platform 4.22, *Multiple networks*: user-defined networks
  and ClusterUserDefinedNetworks (docs.redhat.com).
- OpenShift Container Platform 4.22, *Virtualization*: connecting virtual
  machines to user-defined networks (docs.redhat.com).
