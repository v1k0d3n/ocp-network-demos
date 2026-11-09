# Networking patterns for virtualization on OpenShift

This is the running list of the networking patterns this repository
demonstrates. Each one answers a question an administrator asks when moving
virtual machines from an on-premises hypervisor to OpenShift Virtualization,
and each one is (or will be) a lab that follows the
[lab contract](lab-contract.md) and the `labs/_template` layout.

Keep this file current: add a row when you propose a pattern, and change its
status when the lab lands. `just patterns` checks that every lab in `labs/`
is listed here and that every pattern marked **available** has a lab.

## How to read a pattern

| Field | Meaning |
|---|---|
| **Lab** | The lab id and directory under `labs/`. Starts with the main catalog ID. |
| **Status** | `available` (lab exists and passes `labs verify`), `planned` (designed here, not built yet), or `idea` (worth doing, not designed). |
| **Persona** | Who asks: administrator, network administrator, security administrator, developer, or VM owner. |
| **Hypervisor equivalent** | The generic concept an administrator already knows (virtual switch, VLAN-backed VM network, distributed firewall...). Never a product name. |
| **Builds** | What the lab creates, in the order of its stages. |
| **Shows** | The moment the learner should notice; the same moment `verify.sh` asserts. |
| **Needs** | `topology` and `fabric` from `lab.yml`, plus operators and components. |
| **Variables** | Every environment-specific value. Defaults are documentation-safe; **required** means there is no safe default and the lab won't render until you set it in `envs/local.env`. |

### Rules that keep patterns portable

1. **Nothing about a specific site is hard-coded.** Interface names, VLAN IDs,
   subnets, gateways, ASNs, peer addresses and node selectors are variables.
2. **Defaults come from documentation ranges** (see CONTRIBUTING.md). Values
   that only make sense for a real site (NIC names, a router's address) have
   no default and are marked required.
3. **Shared values use `CLUSTER_*`** from the environment profile (for example
   `CLUSTER_UPLINK_BRIDGE` and `CLUSTER_PHYSNET_NAME`), so one profile serves
   every lab. Lab-only values use the lab's prefix (`C02_…`).
4. **Labs never change shared node networking on their own.** Bridges, bonds,
   bridge mappings and BGP routers are installed once from `components/`; a
   lab only adds its own networks and workloads on top. Patterns that must
   touch node networking say so under **Needs** and keep it in a separate,
   clearly explained stage.
5. **VMs where it matters, pods where it doesn't.** Patterns about VM behavior
   (live migration, hot-plug, MAC addresses) use VirtualMachines and need
   OpenShift Virtualization. Patterns about the network itself may use pods so
   they run on any cluster, and say so in the README.

## Pattern index

| Story | Lab | Pattern | Status | Topology | Fabric |
|---|---|---|---|---|---|
| S1 | `c02-localnet-vlan` | VLAN-backed VM network on the shared uplink | planned | sno | none |
| S1 | `c03-localnet-dedicated-uplink` | VLAN-backed VM network on a dedicated NIC or bond | planned | hardware | none |
| S1 | `c04-linux-bridge-vlan` | Classic Linux bridge VM network, compared with Localnet | planned | hardware | none |
| S1 | `c06-l2-private-network` | Private VM network with no uplink | planned | sno | none |
| S1 | `c08-nmstate-safe-rollback` | Host networking as code, with automatic rollback | planned | sno | none |
| S2 | `c13-static-ip-and-mac` | Static IPs and managed MAC addresses for VMs | planned | sno | none |
| S2 | `c14-persistent-ip-live-migration` | VM keeps its IP through live migration | planned | multi-node | none |
| S2 | `c16-nic-hotplug-and-link-state` | Add, swap and disconnect VM NICs while running | planned | sno | none |
| S2 | `c11-live-migration-network` | Dedicated live-migration network | idea | hardware | none |
| S3 | `c21-udn-tenant-isolation` | Tenant isolation with overlapping subnets | **available** | sno | none |
| S3 | `c22-layered-segmentation` | Micro-segmentation with an administrator guardrail | planned | sno | none |
| S3 | `c24-vlan-network-firewall` | Firewalling and port isolation on VLAN networks | planned | sno | none |
| S3 | `c26-policy-audit-logging` | Audit log of allowed and denied flows | idea | sno | none |
| S4 | `c29-metallb-l2-vip` | Load-balancer VIP for a VM on the local network | planned | sno | none |
| S4 | `c33-egress-control` | Fixed egress source IP and destination allowlist | planned | sno | none |
| S4 | `c31-vm-dns-names` | DNS names for VMs | idea | sno | none |
| S5 | `c40-troubleshooting` | Flow visibility and path tracing | planned | sno | none |
| S6 | `a01-bgp-route-advertisements` | Routable VM networks with BGP, no NAT | planned | sno | router |
| S6 | `a02-vrf-lite` | Tenant networks in separate VRFs | idea | sno | router |
| S6 | `c30-metallb-bgp` | Routed load-balancer VIPs with BGP | idea | multi-node | router |
| S7 | `a03-evpn-ip-vrf` | Join an EVPN fabric (routed, IP-VRF) | idea | multi-node | evpn |
| S7 | `a04-evpn-mac-vrf` | Stretch a VM network over EVPN (MAC-VRF) | idea | multi-node | evpn |
| S8 | `a12-sriov-vm` | SR-IOV for high-throughput VMs | idea | hardware | none |

Stories S1–S8 are the user stories in the talk's use-case catalog. S9
(design-time decisions) and S10 (known gaps) are presentation material, not
labs.

---

## S1: "I need my VMs on my existing VLANs"

### c02-localnet-vlan: VLAN-backed VM network on the shared uplink

- **Status:** planned (lab written, [README](../labs/c02-localnet-vlan/README.md); mark available after `just cycle c02-localnet-vlan` passes)
- **Persona:** administrator (with the network administrator providing a trunk port)
- **Hypervisor equivalent:** a VLAN-backed VM network on a distributed virtual switch
- **Catalog:** C-02, C-05
- **Builds:**
  1. A namespace and a `ClusterUserDefinedNetwork` with `topology: Localnet`, the bridge mapping's physical network name, a VLAN ID and no IPAM
  2. A VM (static VLAN address from cloud-init, small web server) and a test pod (static VLAN address from its network selection annotation)
- **Shows:** the pod reaches the VM on the VLAN, and the VLAN's gateway answers, which proves frames leave the node tagged. The same network can also be built from the console.
- **Needs:** OpenShift Virtualization; `components/kubernetes-nmstate` with a bridge mapping named `CLUSTER_PHYSNET_NAME` (checked by pre-flight); a switch port that trunks the VLAN to the nodes
- **Variables:**

  | Variable | Default | Meaning |
  |---|---|---|
  | `CLUSTER_PHYSNET_NAME` | profile | Bridge-mapping name (shared) |
  | `C02_VLAN_ID` | `100` | VLAN carried on the trunk |
  | `C02_PREFIX` | `24` | Prefix length of the VLAN subnet |
  | `C02_VM_IP` / `C02_CLIENT_IP` | `198.51.100.10` / `198.51.100.11` | Free addresses for the VM and the test pod |
  | `C02_GATEWAY_IP` | required | Address on the VLAN that answers ping (usually its router) |
  | `C02_VM_MAC` | `02:00:00:00:02:0a` | MAC of the VM's VLAN NIC |
  | `C02_MTU` | `1500` | Network MTU |
  | `C02_VM_IMAGE` / `C02_TEST_IMAGE` | Fedora container disk / UBI 9 python | Workload images |

### c03-localnet-dedicated-uplink: VLAN-backed VM network on a dedicated NIC or bond

- **Status:** planned
- **Persona:** administrator
- **Hypervisor equivalent:** separate uplinks for VM traffic and management, with teamed NICs
- **Catalog:** C-03, C-09, C-12
- **Builds:**
  1. A separate stage with an NNCP that creates an OVS bridge on a bond of the given NICs, and a bridge mapping for it
  2. A Localnet `ClusterUserDefinedNetwork` on that mapping, and two workloads
- **Shows:** VM traffic leaves on the dedicated bond, not on the cluster uplink (Networking > NodeNetworkState topology view); pulling one link keeps traffic flowing.
- **Needs:** a second NIC (or pair) on every selected node; `kubernetes-nmstate`. This lab changes node networking, so it is `hardware` and its NNCP stage explains the rollback behavior.
- **Variables:**

  | Variable | Default | Meaning |
  |---|---|---|
  | `C03_NODE_SELECTOR` | `node-role.kubernetes.io/worker=` | Nodes that get the bridge |
  | `C03_NICS` | required | Interface names for the bond, for example `["eno2","eno3"]` |
  | `C03_BOND_MODE` | `active-backup` | `active-backup` or `balance-slb` (OVS bond) |
  | `C03_BRIDGE` | `br-vm` | OVS bridge name |
  | `C03_PHYSNET_NAME` | `physnet-vm` | Bridge-mapping name for the new bridge |
  | `C03_VLAN_ID` | `101` | VLAN carried on the bond |
  | `C03_VM_SUBNET` | `203.0.113.0/24` | Subnet on that VLAN |

### c04-linux-bridge-vlan: Classic Linux bridge VM network

- **Status:** planned
- **Persona:** administrator
- **Hypervisor equivalent:** a standard (per-host) virtual switch with a VLAN
- **Catalog:** C-04, C-25
- **Builds:**
  1. An NNCP Linux bridge on a given NIC
  2. A `NetworkAttachmentDefinition` (`cnv-bridge`) with a VLAN, and two VMs
- **Shows:** the same result as c02 with a different data path. The README compares when to choose a Linux bridge and when to choose Localnet, and turns on `portIsolation` to show private-VLAN-like isolation.
- **Needs:** a spare NIC; `kubernetes-nmstate`; OpenShift Virtualization
- **Variables:** `C04_NODE_SELECTOR`, `C04_NIC` (required), `C04_BRIDGE` (`br-lab`), `C04_VLAN_ID` (`102`), `C04_VM_SUBNET` (`192.0.2.0/24`)

### c06-l2-private-network: Private VM network with no uplink

- **Status:** planned
- **Persona:** administrator, developer
- **Hypervisor equivalent:** a virtual switch with no physical uplink (an app-tier private segment)
- **Catalog:** C-06
- **Builds:** a namespace-scoped Layer2 secondary `UserDefinedNetwork` (or a `ClusterUserDefinedNetwork` across two namespaces) and two VMs attached to it as a second NIC
- **Shows:** the VMs share a private L2 segment across nodes with no switch configuration; nothing outside the segment can reach it.
- **Needs:** nothing beyond OVN-Kubernetes (OpenShift Virtualization for the VM variant)
- **Variables:** `C06_PRIVATE_SUBNET` (`192.0.2.0/24`), `C06_MTU` (`1400`)

### c08-nmstate-safe-rollback: Host networking as code, with automatic rollback

- **Status:** planned
- **Persona:** administrator
- **Hypervisor equivalent:** host configuration templates applied to every host
- **Catalog:** C-08, C-12
- **Builds:** a harmless NNCP (a dummy interface with a documentation address), then a deliberately broken NNCP that would cut the node off from its gateway
- **Shows:** the first policy reports `Available`; the broken one is rolled back automatically and the node stays reachable. NodeNetworkConfigurationEnactments show why.
- **Needs:** `kubernetes-nmstate`. Touches node networking only through a dummy interface.
- **Variables:** `C08_NODE_SELECTOR`, `C08_DUMMY_IP` (`203.0.113.1/32`)

---

## S2: "I need my VMs to keep their IPs and MACs, even when they move"

### c13-static-ip-and-mac: Static IPs and managed MAC addresses

- **Status:** planned
- **Persona:** VM owner, administrator
- **Hypervisor equivalent:** VMs with fixed addresses registered in IPAM, and centrally assigned MAC addresses
- **Catalog:** C-13, C-15
- **Builds:** a Layer2 secondary network, a VM with a static address set through cloud-init, and a cloned VM
- **Shows:** the static address survives a restart; KubeMacPool gives the clone a new, non-conflicting MAC from the configured range.
- **Needs:** OpenShift Virtualization
- **Variables:** `C13_SUBNET` (`198.51.100.0/24`), `C13_VM_IP` (`198.51.100.20/24`), `C13_VM_IMAGE` (a public container disk)

### c14-persistent-ip-live-migration: VM keeps its IP through live migration

- **Status:** planned
- **Persona:** VM owner
- **Hypervisor equivalent:** live migration with no address change
- **Catalog:** C-14, C-11
- **Builds:** a namespace on a primary Layer2 `UserDefinedNetwork` with persistent IPs, a VM, and a pod that pings it continuously
- **Shows:** after `virtctl migrate`, the VM is on another node with the same IP and the ping stream shows little or no loss.
- **Needs:** two or more schedulable nodes with shared or migratable storage; OpenShift Virtualization
- **Variables:** `C14_SUBNET` (`192.0.2.0/24`), `C14_VM_IMAGE`

### c16-nic-hotplug-and-link-state: Add, swap and disconnect VM NICs while running

- **Status:** planned
- **Persona:** VM owner
- **Hypervisor equivalent:** adding a NIC, changing a NIC's network, and unchecking "connected" on a running VM
- **Catalog:** C-16, C-17, C-18
- **Builds:** a running VM and two Layer2 secondary networks
- **Shows:** hot-plug a NIC onto network A, move it to network B, then set its link down and back up, without restarting the VM.
- **Needs:** OpenShift Virtualization
- **Variables:** `C16_NET_A_SUBNET` (`192.0.2.0/24`), `C16_NET_B_SUBNET` (`198.51.100.0/24`)

### c11-live-migration-network: Dedicated live-migration network

- **Status:** idea
- **Catalog:** C-11
- **Notes:** needs a NIC per node for migration traffic and changes the HyperConverged resource, which is cluster-wide. It probably belongs in `components/` with a lab that only observes it.

---

## S3: "I need hard tenant isolation and micro-segmentation"

### c21-udn-tenant-isolation: Tenant isolation with overlapping subnets

- **Status:** available ([lab](../labs/c21-udn-tenant-isolation/README.md))
- **Persona:** administrator
- **Hypervisor equivalent:** SDN overlay segments per tenant
- **Catalog:** C-21, A-11
- **Builds:** two namespaces, each on its own primary Layer2 `UserDefinedNetwork` with the same subnet; a web server, Service and client in each
- **Shows:** traffic works inside a tenant; nothing crosses between tenants, by pod IP or by Service, with no NetworkPolicy.
- **Needs:** nothing beyond OVN-Kubernetes
- **Variables:** `C21_TENANT_SUBNET` (`192.0.2.0/24`), `C21_TEST_IMAGE`

### c22-layered-segmentation: Micro-segmentation with an administrator guardrail

- **Status:** planned
- **Persona:** developer (app owner) and security administrator
- **Hypervisor equivalent:** distributed firewall rules per app tier, plus rules app teams can't override
- **Catalog:** C-22, C-23
- **Builds:** a three-tier app (web, app, db) with default-deny and explicit NetworkPolicies; then an `AdminNetworkPolicy` that denies a flow the NetworkPolicies allow, and a `BaselineAdminNetworkPolicy` default
- **Shows:** the developer's policies work; the administrator's guardrail wins even when a developer allows the flow.
- **Needs:** nothing beyond OVN-Kubernetes. The ANP and BANP are cluster-scoped, so they select only the lab's namespaces by label.
- **Variables:** `C22_TEST_IMAGE`

### c24-vlan-network-firewall: Firewalling and port isolation on VLAN networks

- **Status:** planned
- **Persona:** security administrator
- **Hypervisor equivalent:** distributed firewall rules and private VLANs for VLAN-attached VMs
- **Catalog:** C-24, C-25
- **Builds:** two workloads on a Localnet or Layer2 secondary network, then a `MultiNetworkPolicy` that allows only one port
- **Shows:** NetworkPolicy doesn't apply to secondary networks; MultiNetworkPolicy does.
- **Needs:** `useMultiNetworkPolicy: true` on the cluster network operator (a one-time admin change, documented in `components/`)
- **Variables:** `C24_SUBNET` (`203.0.113.0/24`), `C24_ALLOWED_PORT` (`8080`)

### c26-policy-audit-logging: Audit log of allowed and denied flows

- **Status:** idea
- **Catalog:** C-26
- **Notes:** a namespace annotation turns on ACL logging; pairs well with c22 as an optional stage.

---

## S4: "I need to expose VMs and control what leaves the cluster"

### c29-metallb-l2-vip: Load-balancer VIP for a VM on the local network

- **Status:** planned
- **Persona:** administrator, VM owner
- **Hypervisor equivalent:** an SDN or hardware load-balancer VIP
- **Catalog:** C-28, C-29
- **Builds:** an `IPAddressPool` and `L2Advertisement` limited to the lab's Services, a VM (or pod) web server, and a `LoadBalancer` Service
- **Shows:** a client outside the cluster reaches the VIP; on multi-node clusters the VIP moves when the announcing node goes away.
- **Needs:** `components/metallb`
- **Variables:** `C29_VIP_RANGE` (required; a free range on the node network, for example `192.0.2.240-192.0.2.250`), `C29_NODE_SELECTOR`

### c33-egress-control: Fixed egress source IP and destination allowlist

- **Status:** planned
- **Persona:** security administrator
- **Hypervisor equivalent:** NAT rules on the edge, and outbound firewall rules per app
- **Catalog:** C-33, C-34
- **Builds:** an `EgressIP` for the lab namespace and an `EgressFirewall` that allows only listed destinations
- **Shows:** an external echo server logs the EgressIP as the source; a destination that isn't listed is blocked.
- **Needs:** nodes labeled `k8s.ovn.org/egress-assignable`; an external host to test against
- **Variables:** `C33_EGRESS_IP` (required; a free address on the node network), `C33_ALLOWED_CIDR` (`203.0.113.0/24`), `C33_ALLOWED_FQDN` (`www.example.com`), `C33_ECHO_URL` (required)

### c31-vm-dns-names: DNS names for VMs

- **Status:** idea
- **Catalog:** C-31, C-37
- **Notes:** a headless Service with a VM `subdomain` gives each VM a cluster DNS name. Quick to build; good as a stage of another lab.

---

## S5: "I need the flow visibility and troubleshooting I have today"

### c40-troubleshooting: Flow visibility and path tracing

- **Status:** planned
- **Persona:** network administrator
- **Hypervisor equivalent:** flow analytics and dependency mapping tools
- **Catalog:** C-38, C-40
- **Builds:** a small multi-tier app with one deliberately broken path (a NetworkPolicy that drops one flow)
- **Shows:** the Network Observability topology view and its packet-drop filter, then `ovnkube-trace` naming the policy that drops the flow.
- **Needs:** `components/network-observability`
- **Variables:** `C40_TEST_IMAGE`

---

## S6: "I need my workloads routable with BGP, not NATed"

### a01-bgp-route-advertisements: Routable VM networks with BGP

- **Status:** planned
- **Persona:** network administrator
- **Hypervisor equivalent:** an SDN edge router advertising tenant segments into the data center
- **Catalog:** A-01, A-06
- **Builds:** a `ClusterUserDefinedNetwork` (Layer3 or Layer2), a `RouteAdvertisements` resource that selects it by label, and a VM or pod on it
- **Shows:** the external router learns the network's prefix and reaches the workload's own address directly; no NAT on the path.
- **Needs:** `components/frr-route-advertisements` and `components/fabric-router` (or a real router you control)
- **Variables:**

  | Variable | Default | Meaning |
  |---|---|---|
  | `CLUSTER_BGP_ASN` / `CLUSTER_ROUTER_BGP_ASN` | profile | Cluster and router ASNs (shared) |
  | `A01_NETWORK_SUBNET` | `198.51.100.0/24` | Subnet to advertise |
  | `A01_ADVERTISE_LABEL` | `ocp-network-demos/advertise=a01` | Label the RouteAdvertisements selects |
  | `A01_ROUTER_ADDRESS` | required | BGP peer address of the router |

### a02-vrf-lite: Tenant networks in separate VRFs

- **Status:** idea
- **Catalog:** A-02, A-07
- **Notes:** two CUDNs advertised over per-VRF BGP sessions (one VLAN per VRF). Builds on a01 and the fabric router.

### c30-metallb-bgp: Routed load-balancer VIPs with BGP

- **Status:** idea
- **Catalog:** C-30
- **Notes:** the BGP version of c29, with ECMP across nodes and BFD. Needs the fabric router and two or more nodes to be interesting.

---

## S7: "I need OpenShift to plug into my EVPN fabric"

### a03-evpn-ip-vrf and a04-evpn-mac-vrf

- **Status:** idea
- **Catalog:** A-03, A-04
- **Notes:** need an EVPN-capable fabric (`fabric: evpn`), for example a containerlab topology. a03 routes a primary CUDN into an IP-VRF; a04 stretches a Layer2 network to a host outside the cluster. Confirm the support status for the target OpenShift version before building.

---

## S8: "I need high-performance data planes"

### a12-sriov-vm: SR-IOV for high-throughput VMs

- **Status:** idea
- **Catalog:** A-12, A-13
- **Notes:** hardware-specific (SR-IOV NICs and the SR-IOV Network Operator). Variables would cover the PF name, VF count and resource name, all required.

---

## Adding a pattern

1. Add a row to the [pattern index](#pattern-index) with status `idea` or
   `planned`, and a section under its story using the fields above.
2. To build it: `bin/labs new <lab id>`, then copy the variables from the
   pattern into `lab.yml` (same names, same defaults).
3. When the lab passes `just cycle <lab id>` on a real cluster, set its status
   to `available` and link the lab's README.
4. Run `just patterns` and `just check`.
