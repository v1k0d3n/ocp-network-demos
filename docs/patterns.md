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
| **Status** | `available` (lab exists and passes `labs verify`), `planned` (designed here, not built yet), or `idea` (worth doing, not designed). A lab becomes available after `just cycle <id>` passes (deploy, verify, destroy), or, for labs that share state with a fabric router or another lab and are left deployed, after `labs verify <id>` passes on a deployed lab; the status line says which and when. |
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
   `CLUSTER_PHYSNET_NAME` and `CLUSTER_BGP_ASN`), so one profile serves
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

A linked lab id opens that lab's folder (its README explains how to run it);
a pattern name jumps to its details below.

| Story | Lab | Pattern | Status | Topology | Fabric |
|---|---|---|---|---|---|
| S1 | [`c02-localnet-vlan`](../labs/c02-localnet-vlan/) | [VLAN-backed VM network on the shared uplink](#c02-localnet-vlan-vlan-backed-vm-network-on-the-shared-uplink) | **available** | sno | none |
| S1 | `c03-localnet-dedicated-uplink` | [VLAN-backed VM network on a dedicated NIC or bond](#c03-localnet-dedicated-uplink-vlan-backed-vm-network-on-a-dedicated-nic-or-bond) | planned | hardware | none |
| S1 | [`c04-linux-bridge-vlan`](../labs/c04-linux-bridge-vlan/) | [Classic Linux bridge VM network, compared with Localnet](#c04-linux-bridge-vlan-classic-linux-bridge-vm-network) | **available** | hardware | none |
| S1 | [`c06-l2-private-network`](../labs/c06-l2-private-network/) | [Private VM network with no uplink](#c06-l2-private-network-private-vm-network-with-no-uplink) | **available** | sno | none |
| S1 | `c08-nmstate-safe-rollback` | [Host networking as code, with automatic rollback](#c08-nmstate-safe-rollback-host-networking-as-code-with-automatic-rollback) | planned | sno | none |
| S2 | `c13-static-ip-and-mac` | [Static IPs and managed MAC addresses for VMs](#c13-static-ip-and-mac-static-ips-and-managed-mac-addresses) | planned | sno | none |
| S2 | `c14-persistent-ip-live-migration` | [VM keeps its IP through live migration](#c14-persistent-ip-live-migration-vm-keeps-its-ip-through-live-migration) | planned | multi-node | none |
| S2 | `c16-nic-hotplug-and-link-state` | [Add, swap and disconnect VM NICs while running](#c16-nic-hotplug-and-link-state-add-swap-and-disconnect-vm-nics-while-running) | planned | sno | none |
| S2 | `c11-live-migration-network` | [Dedicated live-migration network](#c11-live-migration-network-dedicated-live-migration-network) | idea | hardware | none |
| S3 | [`c21-udn-tenant-isolation`](../labs/c21-udn-tenant-isolation/) | [Tenant isolation with overlapping subnets](#c21-udn-tenant-isolation-tenant-isolation-with-overlapping-subnets) | **available** | sno | none |
| S3 | `c22-layered-segmentation` | [Micro-segmentation with an administrator guardrail](#c22-layered-segmentation-micro-segmentation-with-an-administrator-guardrail) | planned | sno | none |
| S3 | `c24-vlan-network-firewall` | [Firewalling and port isolation on VLAN networks](#c24-vlan-network-firewall-firewalling-and-port-isolation-on-vlan-networks) | planned | sno | none |
| S3 | `c26-policy-audit-logging` | [Audit log of allowed and denied flows](#c26-policy-audit-logging-audit-log-of-allowed-and-denied-flows) | idea | sno | none |
| S4 | `c29-metallb-l2-vip` | [Load-balancer VIP for a VM on the local network](#c29-metallb-l2-vip-load-balancer-vip-for-a-vm-on-the-local-network) | planned | sno | none |
| S4 | [`c33-egress-control`](../labs/c33-egress-control/) | [Fixed egress source IP and destination allowlist](#c33-egress-control-fixed-egress-source-ip-and-destination-allowlist) | **available** | sno | none |
| S4 | `c31-vm-dns-names` | [DNS names for VMs](#c31-vm-dns-names-dns-names-for-vms) | idea | sno | none |
| S5 | `c40-troubleshooting` | [Flow visibility and path tracing](#c40-troubleshooting-flow-visibility-and-path-tracing) | planned | sno | none |
| S6 | [`a01-bgp-route-advertisements`](../labs/a01-bgp-route-advertisements/) | [Routable VM networks with BGP, no NAT](#a01-bgp-route-advertisements-routable-vm-networks-with-bgp) | **available** | sno | router |
| S6 | [`a02-vrf-lite`](../labs/a02-vrf-lite/) | [Tenant networks in separate VRFs](#a02-vrf-lite-tenant-networks-in-separate-vrfs) | **available** | sno | router |
| S6 | [`c30-metallb-bgp`](../labs/c30-metallb-bgp/) | [Routed load-balancer VIPs with BGP](#c30-metallb-bgp-routed-load-balancer-vips-with-bgp) | **available** | sno | router |
| S7 | [`a03-evpn-ip-vrf`](../labs/a03-evpn-ip-vrf/) | [Join an EVPN fabric (routed, IP-VRF)](#a03-evpn-ip-vrf-join-an-evpn-fabric-routed-ip-vrf) | **available** | sno | evpn |
| S7 | [`a04-evpn-mac-vrf`](../labs/a04-evpn-mac-vrf/) | [Stretch a VM network over EVPN (MAC-VRF)](#a04-evpn-mac-vrf-stretch-a-vm-network-over-evpn-mac-vrf) | **available** | sno | evpn |
| S7 | [`a05-srv6-l3vpn`](../labs/a05-srv6-l3vpn/) | [SRv6 L3VPN on the node with OpenPERouter](#a05-srv6-l3vpn-srv6-l3vpn-on-the-node-with-openperouter) | **available** | sno | srv6 |
| S8 | `a12-sriov-vm` | [SR-IOV for high-throughput VMs](#a12-sriov-vm-sr-iov-for-high-throughput-vms) | idea | hardware | none |

Stories S1–S8 are the user stories in the talk's use-case catalog. S9
(design-time decisions) and S10 (known gaps) are presentation material, not
labs.

---

## S1: "I need my VMs on my existing VLANs"

### c02-localnet-vlan: VLAN-backed VM network on the shared uplink

- **Status:** available ([lab](../labs/c02-localnet-vlan/README.md); `just cycle c02-localnet-vlan` 6/6, 2026-12-18, on a bridge mapping over a spare trunked NIC)
- **Persona:** administrator (with the network administrator providing a trunk port)
- **Hypervisor equivalent:** a VLAN-backed VM network on a distributed virtual switch
- **Catalog:** C-02, C-05
- **Builds:**
  1. A namespace and a `ClusterUserDefinedNetwork` with `topology: Localnet`, the bridge mapping's physical network name, a VLAN ID and no IPAM
  2. A VM (static VLAN address from cloud-init, small web server) and a test pod (static VLAN address from its network selection annotation)
- **Shows:** the pod reaches the VM on the VLAN, and the VLAN's gateway answers, which proves frames leave the node tagged. The same network can also be built from the console.
- **Needs:** sno, fabric none; OpenShift Virtualization; `components/kubernetes-nmstate` with a bridge mapping named `CLUSTER_PHYSNET_NAME` (checked by pre-flight); a switch port that trunks the VLAN to the nodes
- **Variables:**

  | Variable | Default | Meaning |
  |---|---|---|
  | `CLUSTER_PHYSNET_NAME` | profile | Bridge-mapping name (shared) |
  | `C02_NETWORK` / `C02_NAMESPACE` / `C02_VM_NAME` | `lab-c02-vlan` / `lab-c02-vlan` / `lab-c02-vm-01` | Object names |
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

- **Status:** available ([lab](../labs/c04-linux-bridge-vlan/README.md); deploy, verify 19/19, destroy and redeploy, 2026-12-20, on an existing Linux bridge on a trunked NIC with `C04_NIC` empty; the bridge-creating stage is rendered but not yet run on a cluster)
- **Persona:** administrator
- **Hypervisor equivalent:** a standard (per-host) virtual switch with a VLAN
- **Catalog:** C-04, C-25
- **Builds:**
  1. An NNCP Linux bridge on a given NIC, only when `C04_NIC` is set (the stage has `when: "${C04_NIC}"`). With `C04_NIC` empty the lab uses an existing Linux bridge and creates, and destroys, no NNCP
  2. Two `NetworkAttachmentDefinition`s (`cnv-bridge`) on that bridge with the same VLAN, one with `portIsolation: true`; two VMs on the isolated one and a test pod on the other, all with static addresses
- **Shows:** the same result as c02 with a different data path. The README compares when to choose a Linux bridge and when to choose Localnet. With `portIsolation` the two VMs can't reach each other, while both still reach the gateway and the test pod: private-VLAN-like isolation.
- **Needs:** a spare trunked NIC, or an existing Linux bridge on one; `kubernetes-nmstate`; OpenShift Virtualization
- **Variables:** `C04_NIC` (empty: use the existing bridge), `C04_BRIDGE` (`br-lab`), `C04_VLAN_ID` (`102`), `C04_PREFIX` (`24`), `C04_VM1_IP`/`C04_VM2_IP`/`C04_CLIENT_IP` (`192.0.2.10`-`.12`), `C04_GATEWAY_IP` (required), `C04_VM_PASSWORD` (required); object names `C04_NETWORK`, `C04_NAMESPACE`, `C04_VM1_NAME`/`C04_VM2_NAME` (defaults `lab-c04-...`)

### c06-l2-private-network: Private VM network with no uplink

- **Status:** available ([lab](../labs/c06-l2-private-network/README.md); deploy, verify, destroy cycle 21/21, 2026-12-18)
- **Persona:** administrator, developer
- **Hypervisor equivalent:** a virtual switch with no physical uplink (an app-tier private segment)
- **Catalog:** C-06
- **Builds:** a namespace-scoped Layer2 secondary `UserDefinedNetwork` (or a `ClusterUserDefinedNetwork` across two namespaces) and two VMs attached to it as a second NIC
- **Shows:** the VMs share a private L2 segment across nodes with no switch configuration; nothing outside the segment can reach it.
- **Needs:** nothing beyond OVN-Kubernetes (OpenShift Virtualization for the VM variant)
- **Variables:** `C06_PRIVATE_SUBNET` (`192.0.2.0/24`), `C06_MTU` (`1400`); object names `C06_NETWORK`, `C06_NAMESPACE_A`/`C06_NAMESPACE_B`, `C06_VM1_NAME`/`C06_VM2_NAME` (defaults `lab-c06-...`)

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
- **Needs:** sno, fabric none; nothing beyond OVN-Kubernetes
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

- **Status:** available ([lab](../labs/c33-egress-control/README.md); deploy, verify, destroy cycle 12/12, 2026-12-18)
- **Persona:** security administrator
- **Hypervisor equivalent:** NAT rules on the edge, and outbound firewall rules per app
- **Catalog:** C-33, C-34
- **Builds:** a primary Layer3 `ClusterUserDefinedNetwork` with a VM and a pod, an `EgressIP` for the namespace and an `EgressFirewall` that allows only listed destinations
- **Shows:** an external echo server sees the EgressIP as the source, from the pod and from the VM; a destination that isn't listed is blocked; traffic inside the network is unaffected.
- **Needs:** OpenShift Virtualization; a node labeled `k8s.ovn.org/egress-assignable`; cluster-admin (EgressIP is cluster-scoped); an external host for the echo server (`labs/c33-egress-control/router/echo-server.sh` starts one)
- **Variables:** `C33_EGRESS_IP` (required; a free address on the node network), `C33_ECHO_URL` (required), `C33_ALLOWED_CIDR` (`203.0.113.0/24`), `C33_ALLOWED_FQDN` (`www.example.com`), `C33_BLOCKED_URL` (`http://192.0.2.1/`), `C33_DNS_SERVICE_IP` (`172.30.0.10`), `C33_SUBNET`/`C33_HOST_SUBNET` (`198.51.100.0/24`/`26`), `C33_ECHO_PORT` (`8088`); object names `C33_NETWORK`, `C33_NAMESPACE`, `C33_VM_NAME` (defaults `lab-c33-...`)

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

- **Status:** available ([lab](../labs/a01-bgp-route-advertisements/README.md); `labs verify` 16/16 on the reference cluster, 2026-12-20, including inbound from a LAN client through the upstream router and each workload's outbound source address)
- **Persona:** network administrator
- **Hypervisor equivalent:** an SDN edge router advertising tenant segments into the data center, with SNAT to a fixed address for outbound traffic
- **Catalog:** A-01, A-06
- **Builds:**
  1. A namespace, a primary Layer3 `ClusterUserDefinedNetwork`, an `FRRConfiguration` (neighbor = the router, default VRF) and a `RouteAdvertisements` (`PodNetwork` and `EgressIP`, no `targetVRF`)
  2. Two `EgressIP`s: one for the network's pods, one for its VMs
  3. Two VMs (each serves its name on port 8080) and two test pods
- **Shows:** the router learns each node's slice of the network and reaches a VM at its own address, with no NAT; outbound, pods and VMs leave from their EgressIPs, which are advertised as /32s on the same session.
- **Needs:** sno, fabric router; OpenShift Virtualization; `components/frr-route-advertisements`; a router that peers in its default VRF and accepts the prefixes; two free addresses on the nodes' network; optionally an echo server beyond the router (`labs/c33-egress-control/router/echo-server.sh`).
- **Variables:** `A01_NETWORK`, `A01_NAMESPACE`, `A01_NAME`, `A01_SUBNET` (`198.51.100.0/24`), `A01_HOST_SUBNET` (`26`), `A01_ROUTER_ADDRESS` / `A01_ROUTER_ASN` (required), `A01_EGRESS_IP_PODS` / `A01_EGRESS_IP_VMS` (required), `A01_VM_PASSWORD` (required), optional `A01_CLIENT_SSH` and `A01_ECHO_URL`; see the lab README.
- **Notes:** a Layer3 network gives a VM a new address when it restarts; use a Layer2 network with persistent IPs (a02) when addresses must stay.

### a02-vrf-lite: Tenant networks in separate VRFs

- **Status:** available ([lab](../labs/a02-vrf-lite/README.md); `labs verify` 20/20 on the reference cluster, 2026-12-19, with a firewall between the tenants: one direction open, the other blocked)
- **Persona:** network administrator, with the platform administrator
- **Hypervisor equivalent:** tenant VRF gateways at the edge of an SDN overlay, with a firewall between tenants
- **Catalog:** A-02, A-07
- **Builds:**
  1. Per tenant: a namespace, a primary Layer2 `ClusterUserDefinedNetwork` (its VRF on the node), an `FRRConfiguration` with one neighbor inside that VRF, and a `RouteAdvertisements` with `targetVRF: auto`
  2. Per tenant: a `NodeNetworkConfigurationPolicy` that puts a VLAN interface into the tenant's VRF
  3. Two VMs per tenant and test pods
- **Shows:** each tenant's subnet is advertised only inside its own VRF; inside a tenant traffic stays on the node; between tenants there is no path in the cluster, so the upstream router (and a firewall behind it) decides, per direction.
- **Needs:** sno, fabric router; OpenShift Virtualization, NMState, `components/frr-route-advertisements`; a router with a VRF, VLAN and BGP neighbor per tenant (`labs/a02-vrf-lite/router/vrf-lite.sh` configures a Linux FRR host); optionally a firewall between the router's VRFs for a one-way policy.
- **Variables:** per tenant `A02_NETWORK_*`, `A02_NAMESPACE_*`, `A02_NAME_*`, `A02_SUBNET_*` (`198.51.100.0/24`, `203.0.113.0/24`), `A02_VLAN_*`, `A02_NODE_LINK_*` / `A02_ROUTER_LINK_*` (`192.0.2.0/30`, `192.0.2.4/30`); shared `A02_PARENT_IFACE`, `A02_LINK_MTU`, `A02_NODE_NAME` (required), `A02_VM_PASSWORD` (required), `A02_EXPECT_A_TO_B` / `A02_EXPECT_B_TO_A`; see the lab README.
- **Notes:** single node as written (one /30 per VLAN). After a node reboot the VLAN's VRF binding can race OVN-Kubernetes; verify checks it and the README gives the recovery.

### c30-metallb-bgp: Routed load-balancer VIPs with BGP

- **Status:** available ([lab](../labs/c30-metallb-bgp/README.md); `labs verify` 10/10 on a deployed lab, 2026-12-16, including a LAN client through the upstream firewall)
- **Persona:** network administrator, with the virtualization administrator
- **Hypervisor equivalent:** a load-balancer virtual IP in front of a VM, announced to the data center by the SDN edge
- **Catalog:** C-30
- **Builds:**
  1. A namespace, a primary Layer3 `ClusterUserDefinedNetwork`, an `FRRConfiguration` (neighbor = the router) and a `RouteAdvertisements` (default VRF)
  2. A MetalLB `IPAddressPool` (`autoAssign: false`) and a `BGPAdvertisement` to the existing BGPPeer
  3. A VM with a web server, and a LoadBalancer Service (port 80 to the VM's 8080) with a fixed VIP
- **Shows:** the same VM reached through the VIP and directly at its own address, over one BGP session that MetalLB and route advertisements share.
- **Needs:** sno, fabric router; OpenShift Virtualization; the MetalLB operator with an instance and a BGPPeer to the router (`C30_BGP_PEER`); `components/frr-route-advertisements`; the router must accept the subnet slices and the /32s (`labs/c30-metallb-bgp/router/bgp-peer.sh` configures a Linux FRR host).
- **Variables:**

  | Variable | Default | Meaning |
  |---|---|---|
  | `C30_ROUTER_ADDRESS` / `C30_ROUTER_ASN` | required | Upstream router the nodes peer with, and its ASN |
  | `C30_BGP_PEER` | required | Existing MetalLB BGPPeer to the same router |
  | `C30_NETWORK` / `C30_NAMESPACE` / `C30_VM_NAME` | `lime-net` / `lab-c30-lime` / `lime-vm-01` | Network, namespace and VM |
  | `C30_SUBNET` / `C30_HOST_SUBNET` | `198.51.100.0/24` / `26` | Network subnet and per-node slice |
  | `C30_VIP_POOL` / `C30_VIP` | `203.0.113.96/28` / `203.0.113.100` | Lab address pool and the Service's VIP |
  | `C30_MTU` / `C30_VM_IMAGE` | `1400` / Fedora container disk | Network MTU, VM image |
  | `C30_NODE_ADDRESSES` / `C30_ROUTER_SSH` / `C30_CLIENT_SSH` | router script / router script / verify | Nodes' addresses; where the FRR router runs; a LAN client for end-to-end checks |
- **Notes:** ECMP across nodes and BFD need two or more nodes.

---

## S7: "I need OpenShift to plug into my EVPN fabric"

### a04-evpn-mac-vrf: Stretch a VM network over EVPN (MAC-VRF)

- **Status:** available ([lab](../labs/a04-evpn-mac-vrf/README.md); `labs verify` 11/11 on a deployed lab, 2026-12-16. Left deployed: a03 shares its VTEP)
- **Persona:** network administrator, with the virtualization administrator
- **Hypervisor equivalent:** an SDN edge bridging an overlay segment onto the data center network, or a VLAN stretched by hardware VTEPs
- **Catalog:** A-04
- **Builds:**
  1. A `VTEP` (Unmanaged) and an `FRRConfiguration` with one default-VRF BGP session to the fabric router
  2. A primary Layer2 `ClusterUserDefinedNetwork` with `transport: EVPN` and a MAC-VRF, and a `RouteAdvertisements` that ties it to that session
  3. A VM and a test pod on the network
- **Shows:** a pod and a VM in the cluster and a host behind the fabric router share one subnet; ARP crosses the fabric, and the router learns the VM's MAC and IP as EVPN type-2 routes.
- **Needs:** sno, fabric evpn; bare metal, OpenShift 4.22+, `components/frr-route-advertisements`, gateway `routingViaHost: true` and `ipForwarding: Global`, OpenShift Virtualization, and an EVPN-capable router (`labs/a04-evpn-mac-vrf/router/evpn-peer.sh` configures a Linux FRR host). Live migration needs two or more nodes.
- **Variables:**

  | Variable | Default | Meaning |
  |---|---|---|
  | `A04_NETWORK` | `purple-net` | Network name; names the VTEP, FRRConfiguration and RouteAdvertisements and is their `network` label |
  | `A04_NAMESPACE` / `A04_VM_NAME` | `lab-a04-purple` / `purple-vm-01` | Workload namespace (lab-* for the scoped runner) and VM name |
  | `CLUSTER_BGP_ASN` / `CLUSTER_ROUTER_BGP_ASN` | profile | Cluster and router ASNs (shared) |
  | `A04_ROUTER_ADDRESS` | required | Router underlay address (BGP peer and VTEP) |
  | `A04_VTEP_CIDR` | required | Contains exactly one IPv4 address per node, used as its VTEP |
  | `A04_SUBNET` / `A04_RESERVED_SUBNET` | `198.51.100.0/24` / `198.51.100.240/28` | Stretched segment, and the part kept for hosts outside the cluster |
  | `A04_EXTERNAL_IP` / `A04_EXTERNAL_MAC` | `198.51.100.241` / `02:00:00:00:04:f1` | Test host behind the router |
  | `A04_VNI` / `A04_ROUTE_TARGET` | `300` / `64496:300` | MAC-VRF, the same on both sides |
  | `A04_MTU` | `1400` | Network MTU (underlay MTU minus 50 at most) |
  | `A04_VM_IMAGE` / `A04_TEST_IMAGE` | Fedora container disk / UBI 9 python-311 | Workload images |
  | `A04_NODE_ADDRESSES` / `A04_ROUTER_SSH` | router script only / optional | Nodes' underlay addresses; where the FRR router runs |

### a05-srv6-l3vpn: SRv6 L3VPN on the node with OpenPERouter

- **Status:** available ([lab](../labs/a05-srv6-l3vpn/README.md); `labs verify` 15/15 on a deployed lab, 2026-12-16, including a LAN client through the upstream firewall)
- **Persona:** network administrator
- **Hypervisor equivalent:** an SDN edge router extending a tenant VRF into the provider's L3VPN (MPLS or SRv6) network
- **Catalog:** A-08
- **Builds:** OpenPERouter as an SRv6 PE on the node: IS-IS and a uSID locator on a dedicated underlay VLAN, plus BGP VPNv4 with SRv6 SIDs to the fabric router. Also one L3VPN bound to a Layer2 primary CUDN through the router's veth (in the CUDN's VRF), and a CNF pod.
- **Shows:** a routed tenant network extended over SRv6 with no VLAN per tenant and no VXLAN; optionally reached from the LAN through a firewall in both directions.
- **Needs:** sno, fabric srv6; cluster-admin, `components/openperouter`, `components/frr-route-advertisements`, a spare NIC or VLAN for the underlay, and an SRv6-capable router (`labs/a05-srv6-l3vpn/router/srv6-pe.sh` configures a Linux FRR 10.x host).
- **Topology / fabric:** sno, srv6
- **Variables:**

  | Variable | Default | Meaning |
  |---|---|---|
  | `A05_UNDERLAY_PARENT` / `A05_UNDERLAY_VLAN` | required | Node NIC and VLAN ID of the private underlay link |
  | `A05_UNDERLAY_MTU` | `9000` | Underlay MTU |
  | `A05_NETWORK` / `A05_NAMESPACE` | `amber-net` / `lab-a05-amber` | The CUDN and the CNF's namespace |
  | `A05_SUBNET` / `A05_MTU` | `198.51.100.0/24` / `1400` | CUDN subnet and MTU |
  | `A05_VPN` / `A05_RD` | `amber` / `200` | L3VPN name and RD/route-target number |
  | `A05_PE_ASN` | `64498` | The PE's ASN |
  | `A05_HOST_CIDR` / `A05_PE_HOST_PEER` | `192.0.2.0/28` / `192.0.2.1` | Veth subnet between the host VRF and the PE, and the PE's address |
  | `A05_TEP_CIDR` / `A05_LOCATOR` / `A05_ISIS_NET` | `2001:db8:fe::/64` / `2001:db8:32::/48` / `49.0001.0002.0003.0004.00` | PE tunnel endpoint range, uSID locator, IS-IS NET |
  | `A05_FABRIC_LOOPBACK` | `2001:db8:ff::1` | The fabric router's loopback (BGP peer) |
  | `A05_TEST_IMAGE` | UBI 9 python-311 | CNF image |
  | `A05_ROUTER_*`, `A05_EXTERNAL_*`, `A05_LAN_GATEWAY*`, `A05_CLIENT_SSH` | router script / verify | See `router/srv6-pe.sh` and the lab README |

---

### a03-evpn-ip-vrf: Join an EVPN fabric (routed, IP-VRF)

- **Status:** available ([lab](../labs/a03-evpn-ip-vrf/README.md); `labs verify` 17/17 on a deployed lab, 2026-12-16)
- **Persona:** network administrator
- **Hypervisor equivalent:** per-tenant routers connected to the data center's tenant VRFs
- **Catalog:** A-03
- **Builds:**
  1. One FRRConfiguration per tenant with the same default-VRF neighbor (merged into one session per node)
  2. Per tenant: a namespace, a primary Layer3 `ClusterUserDefinedNetwork` with `transport: EVPN` and an `ipVRF` (L3VNI + route target), and a `RouteAdvertisements` with `targetVRF: auto`
  3. A VM and a test pod on tenant A, a test pod on tenant B
- **Shows:** one BGP session carries both tenants as EVPN type-5 routes; each tenant reaches its own subnet behind the router, routed with no NAT, and has no route to the other tenant's.
- **Needs:** sno, fabric evpn; as a04, plus an existing VTEP (a node has one; a04 creates it). `router/evpn-ip-vrf.sh` builds the router side (VRF, L3VNI bridge and VXLAN device, test host per tenant).
- **Variables:**

  | Variable | Default | Meaning |
  |---|---|---|
  | `A03_VTEP` | required | Existing VTEP shared by all EVPN networks |
  | `A03_ROUTER_ADDRESS` | required | Router's underlay address (BGP peer and VTEP) |
  | `A03_NETWORK_A` / `A03_NETWORK_B` | `cyan-net` / `pink-net` | Tenant network names |
  | `A03_NAMESPACE_A` / `A03_NAMESPACE_B` | `lab-a03-cyan` / `lab-a03-pink` | Tenant namespaces |
  | `A03_VM_NAME` | `cyan-vm-01` | Tenant A's VM |
  | `A03_SUBNET_A` / `A03_SUBNET_B` | `198.51.100.0/24` / `203.0.113.0/24` | Tenant cluster subnets |
  | `A03_HOST_SUBNET` | `26` | Per-node slice of each subnet |
  | `A03_VNI_A` / `A03_VNI_B` | `30040` / `30042` | L3VNIs |
  | `A03_ROUTE_TARGET_A` / `A03_ROUTE_TARGET_B` | `64496:30040` / `64496:30042` | Route targets, the same on both sides |
  | `A03_EXTERNAL_A_ROUTER` / `A03_EXTERNAL_A_IP` | `192.0.2.1/26` / `192.0.2.10` | Tenant A's external subnet and test host |
  | `A03_EXTERNAL_B_ROUTER` / `A03_EXTERNAL_B_IP` | `192.0.2.65/26` / `192.0.2.74` | Tenant B's external subnet and test host |
  | `A03_MTU` | `1400` | Network MTU |
  | `A03_VM_IMAGE` / `A03_TEST_IMAGE` | Fedora container disk / UBI 9 python-311 | Workload images |
  | `A03_NODE_ADDRESSES` / `A03_ROUTER_SSH` | router script only / optional | Nodes' underlay addresses; where the FRR router runs |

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
3. When the lab directory exists, link its id in the index as
   ``[`<lab id>`](../labs/<lab id>/)``. When the lab passes
   `just cycle <lab id>` on a real cluster, set its status to `available`
   and link the lab's README from the pattern's status line.
4. Run `just patterns` and `just check`.
