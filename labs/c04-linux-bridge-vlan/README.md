# c04-linux-bridge-vlan: VLAN-backed VM network on a Linux bridge, with port isolation

## The ask
**Persona:** administrator (with the network administrator providing a trunk port)

"I need my VMs on my existing VLANs, the way I've always done it on Linux
hosts: a bridge on the host, and a VLAN tag per VM network. And I want some
VMs on that VLAN not to see each other."

This is the classic way to put VMs on a VLAN with OpenShift Virtualization: a
**Linux bridge** on the node (made with a NodeNetworkConfigurationPolicy) and
a `NetworkAttachmentDefinition` of type `cnv-bridge` with a VLAN ID. The result
is the same as [c02](../c02-localnet-vlan/) (Localnet), through a different
data path. The bridge plugin's `portIsolation` flag then gives you
private-VLAN-like isolation without touching the switch.

## What it builds

```mermaid
flowchart LR
  subgraph node["OpenShift node"]
    subgraph ns["namespace C04_NAMESPACE"]
      vm1["VM C04_VM1_NAME<br/>eth: C04_VM1_IP"]
      vm2["VM C04_VM2_NAME<br/>eth: C04_VM2_IP"]
      pod["pod client<br/>vlan0: C04_CLIENT_IP"]
    end
    iso["C04_NETWORK-isolated<br/>cnv-bridge, VLAN C04_VLAN_ID<br/>portIsolation: true"]
    shared["C04_NETWORK<br/>cnv-bridge, VLAN C04_VLAN_ID"]
    br["Linux bridge C04_BRIDGE<br/>(NNCP on C04_NIC, or existing)"]
    vm1 --- iso
    vm2 --- iso
    pod --- shared
    iso --- br
    shared --- br
  end
  br -- "802.1Q trunk" --> sw["physical switch"]
  sw --- gw["VLAN gateway<br/>C04_GATEWAY_IP"]
  vm1 -. "blocked: isolated to isolated" .- vm2
```

| Stage | Creates | Why it's separate |
|---|---|---|
| `10-bridge` | `NodeNetworkConfigurationPolicy` `lab-c04-C04_BRIDGE`: Linux bridge `C04_BRIDGE` on `C04_NIC`, trunking VLAN `C04_VLAN_ID`. **Only when `C04_NIC` is set** | Node configuration, and optional: see [Two ways to get the bridge](#two-ways-to-get-the-bridge) |
| `20-network` | namespace `C04_NAMESPACE`; `NetworkAttachmentDefinition`s `C04_NETWORK` (static IPAM, for the test pod) and `C04_NETWORK-isolated` (`portIsolation: true`, for the VMs), both `cnv-bridge` on `C04_BRIDGE` with VLAN `C04_VLAN_ID` | The networks must exist before anything attaches |
| `30-workloads` | VMs `C04_VM1_NAME` and `C04_VM2_NAME` (cloud-init sets their VLAN addresses and starts a small web server), pod `client` (static VLAN address) | Workloads |

Every workload keeps its first interface on the cluster network, which holds
the default route. The VLAN is a second interface, like a VM with a management
NIC and a data NIC.

Each VM's web server answers on its VLAN address, port 8080: `/` returns the
VM's name, `/ping/<ip>` pings an address from inside the VM, and `/fetch/<ip>`
fetches another VM's page. That lets you test VM-to-VM and VM-to-gateway
traffic from the test pod, with no SSH or console.

### Two ways to get the bridge

| `C04_NIC` | What the lab does | When to use it |
|---|---|---|
| a NIC name, e.g. `eth1` | Stage `10-bridge` creates `C04_BRIDGE` on that NIC with an NNCP; `labs destroy` removes the bridge (interfaces set to absent first) and the NNCP | A spare NIC whose switch port trunks `C04_VLAN_ID` |
| empty | Stage `10-bridge` is skipped (`when: "${C04_NIC}"` in `lab.yml`). The networks attach to an **existing** Linux bridge named `C04_BRIDGE`. The lab creates no NNCP, and `labs destroy` deletes only its namespace, networks, VMs, pod and QuickStart | The cluster already has a Linux bridge on a trunk, used by other VMs. The lab only adds ports to it |

A skipped stage is skipped by `render`, `plan`, `deploy` and `destroy` alike,
so the lab never adopts, changes or deletes a bridge it didn't create. Destroy
the lab before switching modes. `labs verify` checks the bridge exists either
way, and that the lab's NNCP is Available when it made one.

### What a packet sees

```mermaid
sequenceDiagram
  participant V1 as VM C04_VM1_NAME
  participant B as Linux bridge C04_BRIDGE
  participant V2 as VM C04_VM2_NAME
  participant G as VLAN gateway (via uplink)
  V1->>B: ARP for C04_GATEWAY_IP (isolated port)
  B->>G: out the uplink, 802.1Q tag C04_VLAN_ID
  G-->>B: reply, tagged
  B-->>V1: tag removed, delivered
  V1->>B: ARP for C04_VM2_IP
  B--xV2: dropped: both ports are isolated
```

## Linux bridge or Localnet?

Both put VMs on an existing VLAN with their own addresses. They differ in who
switches the frames and what you can add on top.

| | Linux bridge (this lab) | Localnet (c02) |
|---|---|---|
| Data path | The node's Linux bridge; OVN-Kubernetes is not involved | OVS, programmed by OVN-Kubernetes, through a bridge mapping |
| Network object | A `NetworkAttachmentDefinition` you write in each namespace | A `ClusterUserDefinedNetwork` (or UDN); OVN generates the NADs |
| Node setup | A Linux bridge per uplink (NNCP) | An OVN bridge mapping per uplink (NNCP), on `br-ex` or a separate OVS bridge |
| Policy | Not covered by `MultiNetworkPolicy` with OVN-Kubernetes; `portIsolation` is the only built-in control | `MultiNetworkPolicy` works on Localnet networks (pattern c24) |
| Isolation between VMs on one VLAN | `portIsolation: true` (private-VLAN-like) | Policies |
| Live migration, persistent IPs | Works (addresses live in the guest) | Works; OVN IPAM can also keep the address |
| Shared uplink with the cluster | Needs its own NIC (a NIC can't be in a Linux bridge and `br-ex`) | Can share `br-ex` |
| Familiar to | Admins of KVM, RHV or plain Linux hosts | Admins of distributed virtual switches |

**Choose Localnet** for new work: it's the preferred, OVN-integrated path, it
can share the cluster's uplink, and it supports network policies. **Choose a
Linux bridge** when you already have one (as on the reference cluster), when
you want the simplest possible data path to debug with `bridge` and `ip`, or
when `portIsolation` is all the segmentation you need.

## Before you start (admin, once per cluster)
1. Install the NMState operator (`components/kubernetes-nmstate`).
2. Either have a **spare NIC** with no address and no other configuration
   (set `C04_NIC`), or an **existing Linux bridge** on a trunk port (set
   `C04_BRIDGE` to its name and leave `C04_NIC` empty).
3. Ask the network administrator to trunk VLAN `C04_VLAN_ID` to that port.

## Variables
Set these in `envs/local.env`. All defaults are documentation values.

| Variable | Default | Meaning |
|---|---|---|
| `C04_NIC` | empty | Spare NIC for the lab's own bridge; empty = use the existing bridge `C04_BRIDGE` and create no NNCP |
| `C04_BRIDGE` | `br-lab` | Linux bridge the networks attach to |
| `C04_NETWORK` | `lab-c04-vlan` | Shared network (NAD); the isolated one is `C04_NETWORK-isolated`; the namespace's `network` label |
| `C04_NAMESPACE` | `lab-c04-vlan` | Namespace for the VMs and the test pod |
| `C04_VM1_NAME` / `C04_VM2_NAME` | `lab-c04-vm-01` / `-02` | Names of the VMs |
| `C04_VLAN_ID` | `102` | VLAN on the trunk |
| `C04_PREFIX` | `24` | Prefix length of the VLAN subnet |
| `C04_VM1_IP` / `C04_VM2_IP` | `192.0.2.10` / `.11` | Free addresses for the VMs |
| `C04_CLIENT_IP` | `192.0.2.12` | Free address for the test pod |
| `C04_GATEWAY_IP` | **required** | Address on the VLAN that answers ping, usually its router |
| `C04_VM1_MAC` / `C04_VM2_MAC` | `02:00:00:00:04:0a` / `0b` | MACs of the VMs' VLAN NICs (unique on the VLAN) |
| `C04_VM_IMAGE` | `quay.io/containerdisks/fedora:latest` | VM disk (needs NetworkManager, iputils and python3) |
| `C04_VM_PASSWORD` | **required** | Password of the VMs' `fedora` user (keep it in your profile only) |
| `C04_TEST_IMAGE` | UBI 9 python | Test pod image |

## Run it
```bash
bin/labs env c04-linux-bridge-vlan >> envs/local.env   # once: then fill in anything marked required
bin/labs plan c04-linux-bridge-vlan
bin/labs deploy c04-linux-bridge-vlan --step
bin/labs verify c04-linux-bridge-vlan
bin/labs learn c04-linux-bridge-vlan
bin/labs destroy c04-linux-bridge-vlan
```

## Learn it
- `labs deploy --step` explains each stage as it lands (and says when
  `10-bridge` is skipped).
- `labs learn c04-linux-bridge-vlan` walks through the bridge, the two
  networks, traffic to the gateway and the isolation, with predictions first.
- In the web console: **? (Help) > Quick Starts**, search for "c04".
- `labs topology c04-linux-bridge-vlan` shows each workload's interfaces.

## What to look at
```bash
oc get network-attachment-definitions -n lab-c04-vlan -o yaml
oc get vmi -n lab-c04-vlan -o wide
oc exec -n lab-c04-vlan client -- curl -s http://192.0.2.10:8080/ping/192.0.2.11   # unreachable
oc exec -n lab-c04-vlan client -- curl -s http://192.0.2.10:8080/ping/192.0.2.1    # reachable (the gateway)
# On the node (read-only): the VMs' ports carry the "isolated" flag
oc debug node/<node> -- chroot /host bridge -d link show master br-lab
```

## Talking points
- Same outcome as c02, different plumbing: a Linux bridge switches the frames
  and tags them, OVN never sees them. That's why it feels familiar to anyone
  who ran KVM hosts, and why OVN features (network policies, generated NADs)
  don't apply.
- One flag, `portIsolation: true`, turns every port made from that network
  into a private VLAN's **isolated** port: VMs can't reach each other, but
  they reach the uplink (and so the gateway) and any non-isolated port. No
  switch configuration, no ACLs.
- The isolation is per network, not per VLAN: the same VLAN can have isolated
  and ordinary ports side by side, as the test pod shows.
- The bridge is node configuration, declared once with NMState. The lab can
  bring its own or use one that's already there, and never touches a bridge
  it didn't create.

## Equivalent on an on-premises hypervisor
A VLAN port group on a standard (per-host) virtual switch; with
`portIsolation`, a private VLAN's isolated ports.

## Limits
- On a single node, VM-to-pod traffic is switched inside the node's bridge and
  never reaches the wire; the **gateway** checks prove traffic leaves the node
  on the VLAN.
- `portIsolation` only separates ports on the **same bridge on the same
  node**. Across nodes, the frames meet on the physical switch, which doesn't
  know about it; use the switch's private VLAN feature, or network policy on
  Localnet, for that.
- With `C04_NIC` empty, the existing bridge's uplink must already allow VLAN
  `C04_VLAN_ID` (kubernetes-nmstate trunks VLANs 2-4094 on Linux bridge ports
  by default). The lab's own bridge allows only `C04_VLAN_ID`.
- The VMs' VLAN NICs are configured by cloud-init with NetworkManager. Other
  guest images need equivalent configuration.
- The VMs' default route stays on the cluster network, so a host on another
  subnet that connects to a VM's VLAN address gets its reply through the
  wrong interface. Test from the VLAN itself (the test pod, or its gateway).
- On the reference cluster, mode "create the bridge" has been rendered but not
  run (no spare trunked NIC); mode "existing bridge" has been deployed,
  verified, destroyed and redeployed.
