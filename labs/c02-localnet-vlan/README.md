# c02-localnet-vlan: VLAN-backed VM network on the shared uplink

## The ask
**Persona:** administrator (with the network administrator providing a trunk port)

"I need my VMs on my existing VLANs, keeping the addresses they already use."

This is the most common question when VMs move from an on-premises hypervisor.
On OpenShift, a VLAN becomes a **Localnet** network: a
`ClusterUserDefinedNetwork` that points at an OVN bridge mapping and tags
traffic with a VLAN ID. VMs attach to it as an ordinary NIC.

## What it builds

```mermaid
flowchart LR
  subgraph node["OpenShift node"]
    subgraph ns["namespace C02_NAMESPACE"]
      vm["VM C02_VM_NAME<br/>eth: C02_VM_IP"]
      pod["pod client<br/>vlan0: C02_CLIENT_IP"]
    end
    net["Localnet network C02_NETWORK<br/>VLAN C02_VLAN_ID"]
    br["OVS bridge<br/>(bridge mapping CLUSTER_PHYSNET_NAME)"]
    vm --- net
    pod --- net
    net --- br
  end
  br -- "802.1Q trunk" --> sw["physical switch"]
  sw --- gw["VLAN gateway<br/>C02_GATEWAY_IP"]
```

| Stage | Creates | Why it's separate |
|---|---|---|
| `10-network` | namespace `C02_NAMESPACE`, `ClusterUserDefinedNetwork` `C02_NETWORK` (Localnet, VLAN `C02_VLAN_ID`, no IPAM) | The network, and the NetworkAttachmentDefinition OVN-Kubernetes generates from it, must exist before anything attaches |
| `20-workloads` | VM `C02_VM_NAME` (cloud-init sets its VLAN address and starts a web server), pod `client` (static VLAN address) | Workloads |

Both workloads keep their first interface on the cluster network, which holds
the default route. The VLAN is a second interface, exactly like a VM with a
management NIC and a data NIC.

### What a packet sees

```mermaid
sequenceDiagram
  participant P as pod client (vlan0)
  participant O as OVS on the node
  participant S as physical switch
  participant G as VLAN gateway
  P->>O: ICMP echo to C02_GATEWAY_IP (untagged)
  O->>S: same frame, 802.1Q tag C02_VLAN_ID
  S->>G: delivered on the VLAN
  G-->>S: echo reply
  S-->>O: tagged reply
  O-->>P: tag removed, delivered to vlan0
```

## Before you start (admin, once per cluster)
1. Install the NMState operator (`components/kubernetes-nmstate`).
2. Create an OVN bridge mapping named like `CLUSTER_PHYSNET_NAME` on the nodes,
   on an OVS bridge whose uplink is a **trunk** (examples for the cluster's
   uplink and for a spare NIC in `components/kubernetes-nmstate/README.md`). `labs deploy`
   checks that it exists before creating anything.
3. Ask the network administrator to trunk VLAN `C02_VLAN_ID` to the port(s)
   behind the mapped bridge.

## Variables
Set these in `envs/local.env`. All defaults are documentation values.

| Variable | Default | Meaning |
|---|---|---|
| `CLUSTER_PHYSNET_NAME` | profile | Bridge-mapping name (shared by all Localnet labs) |
| `C02_NETWORK` | `lab-c02-vlan` | Name of the network; the namespace carries it as its `network` label |
| `C02_NAMESPACE` | `lab-c02-vlan` | Namespace for the VM and the test pod |
| `C02_VM_NAME` | `lab-c02-vm-01` | Name of the VM |
| `C02_VLAN_ID` | `100` | VLAN on the trunk |
| `C02_PREFIX` | `24` | Prefix length of the VLAN subnet |
| `C02_VM_IP` | `198.51.100.10` | Free address for the VM |
| `C02_CLIENT_IP` | `198.51.100.11` | Free address for the test pod |
| `C02_GATEWAY_IP` | **required** | Address on the VLAN that answers ping, usually its router |
| `C02_VM_MAC` | `02:00:00:00:02:0a` | MAC of the VM's VLAN NIC (unique on the VLAN) |
| `C02_MTU` | `1500` | Network MTU, no larger than the uplink's |
| `C02_VM_IMAGE` | `quay.io/containerdisks/fedora:latest` | VM disk (needs NetworkManager and python3) |
| `C02_TEST_IMAGE` | UBI 9 python | Test pod image |

## Run it
```bash
bin/labs env c02-localnet-vlan >> envs/local.env   # once: then fill in anything marked required
bin/labs plan c02-localnet-vlan
bin/labs deploy c02-localnet-vlan --step
bin/labs verify c02-localnet-vlan
bin/labs learn c02-localnet-vlan
bin/labs destroy c02-localnet-vlan
```

## Learn it
- `labs deploy --step` explains each stage as it lands.
- `labs learn c02-localnet-vlan` walks through the network, both interfaces,
  traffic on the VLAN and the gateway, with predictions first.
- In the web console: **? (Help) > Quick Starts**, search for "c02".
- `labs topology c02-localnet-vlan` shows each workload's interfaces.

## What to look at
```bash
oc get clusteruserdefinednetwork lab-c02-vlan -o yaml
oc get network-attachment-definitions -n lab-c02-vlan
oc get pod client -n lab-c02-vlan -o json \
  | jq '.metadata.annotations["k8s.v1.cni.cncf.io/network-status"] | fromjson'
oc exec -n lab-c02-vlan client -- curl -s http://198.51.100.10:8080/
```

## Talking points
- A VLAN is a network object, not node configuration. The node work (bridge
  mapping, trunk) happens once; every VLAN after that is one small YAML object
  or a few clicks in the console.
- `ipam: Disabled` matches how existing VLANs work: addresses come from the
  workload (cloud-init, a static config, or the network's own DHCP server), so
  VMs keep their addresses when they move.
- The same network serves VMs and pods.
- Localnet is the preferred way to connect VMs to VLANs. The Linux-bridge
  approach (c04) still works and is compared there.

## Equivalent on an on-premises hypervisor
A VLAN-backed VM network on a distributed virtual switch, with the host
uplinks trunking that VLAN.

## Limits
- On a single node, VM-to-pod traffic is switched inside OVS and never reaches
  the wire; the **gateway** check is what proves traffic leaves the node on the
  VLAN.
- The VM's VLAN NIC is configured by cloud-init with NetworkManager. Other
  guest images need equivalent configuration.
- The lab doesn't create the bridge mapping or touch node networking.
- The VM's default route stays on the cluster network, so a host on another
  subnet that connects to the VM's VLAN address gets its reply through the
  wrong interface. Test from the VLAN itself (the test pod, or its gateway), or
  give the guest a route for that subnet via the VLAN.
- The mapped bridge must sit on a **trunk** port. If its uplink is already a
  VLAN subinterface (for example `bond0.100`, a common install-time layout for
  `br-ex`), tagged frames would be double-tagged and never arrive. Pre-flight
  warns about this; map a bridge on a trunk NIC or bond instead (pattern c03).
