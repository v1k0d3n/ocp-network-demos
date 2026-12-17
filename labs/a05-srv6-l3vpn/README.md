# a05-srv6-l3vpn: SRv6 L3VPN on the node with OpenPERouter (amber)

OpenPERouter runs on each node as an SRv6 **PE**:
- **Underlay:** IS-IS and a uSID locator on a dedicated VLAN.
- **Overlay:** BGP VPNv4 with SRv6 SIDs to the fabric router.
- **Workloads:** a primary user-defined network (`amber-net`) is bound to one L3VPN (`amber`) through the router's veth. A CNF pod on it is reachable at its own address over SRv6, with no VLAN per tenant, no VXLAN and no NAT.

```mermaid
flowchart LR
  subgraph node["OpenShift node"]
    cnf["CNF pod<br/>amber-net (A05_SUBNET)"] --> vrf["VRF amber-net<br/>FRR-K8s AS CLUSTER_BGP_ASN"]
    vrf -- "veth host-s-&lt;rd&gt; ↔ pe-s-&lt;rd&gt;" --- pe
    subgraph pens["netns perouter (OpenPERouter)"]
      pe["VRF amber · AS A05_PE_ASN<br/>locator A05_LOCATOR"]
    end
  end
  pe == "IS-IS + SRv6 (H.Encaps.Red)<br/>VLAN A05_UNDERLAY_VLAN" ==> fab["fabric router<br/>VRF amber · AS CLUSTER_ROUTER_BGP_ASN"]
  fab --- ext["test host<br/>A05_EXTERNAL_IP"]
  fab -. "optional: default via A05_LAN_GATEWAY" .-> gw["firewall / LAN"]
```

## What it builds

| Stage | Objects | Why |
|---|---|---|
| `10-underlay` | `Underlay` (openperouter-system), helper DaemonSet + ConfigMap | The helper creates the underlay VLAN interface, and OpenPERouter moves it into its namespace. IS-IS, the uSID locator and one eBGP VPNv4 session to the fabric router's loopback. |
| `20-vpn` | `L3VPN`, Namespace, Layer2 primary CUDN, FRRConfiguration (in the CUDN's VRF), RouteAdvertisements (`targetVRF: auto`) | The L3VPN creates a VRF and a veth. The helper puts the host leg into the CUDN's VRF, and FRR-K8s peers with the router there. This is the VRF-lite pattern, with the veth in place of a VLAN. |
| `30-workloads` | Pod `cnf` (web server on 8080, curl) | Something to reach |

`router/srv6-pe.sh` (`show|apply|remove|status`) configures a Linux FRR host as the fabric router: IS-IS, the SRv6 locator, the VPN peer group and VRF `amber` with a test host. It can also route the VPN through a gateway such as a firewall: set `A05_LAN_GATEWAY` and `A05_LAN_GATEWAY_DEV`.

## Before you start

- **Cluster-admin.** Install `components/openperouter` and `components/frr-route-advertisements`. The lab writes into `openperouter-system` and runs a privileged helper there, which the scoped lab-runner can't do.
- **A dedicated underlay VLAN** on a NIC that nothing else uses (`A05_UNDERLAY_PARENT`), carried only to the fabric router:
  - No gateway, DHCP or RA on it. It is a private link.
  - Jumbo frames end to end (`A05_UNDERLAY_MTU`): SRv6 adds 40+ bytes.
  - The node only routes on it and sends no BPDUs, so spanning tree is unaffected.
- **Fabric router.** FRR 10.x with isisd (installing FRR on Fedora: [docs/fabric-router.md](../../docs/fabric-router.md)): `router/srv6-pe.sh` starts isisd if the FRR service didn't. `A05_ROUTER_LOCATOR` (the fabric router's locator) must sit in the same /32 uSID block as `A05_LOCATOR`.
- **Kernel.** OpenPERouter recommends 5.18+. RHEL 9's 5.14 has the needed SRv6 behaviors backported (H.Encaps.Red, End.DT4/DT46, uSID next-csid).
- **For the LAN path through a firewall**, the gateway must:
  - learn `A05_SUBNET` from the fabric router (BGP, and allow it in any import filter), and
  - permit the traffic.

  Set `A05_CLIENT_SSH` (`user@host`, or `local`) to have `labs verify` test this path.

## Profile (`envs/local.env`)

| Variable | Default | Meaning |
|---|---|---|
| `A05_UNDERLAY_PARENT` / `A05_UNDERLAY_VLAN` | **required** | Node NIC and VLAN ID of the private underlay link |
| `A05_UNDERLAY_MTU` | `9000` | MTU of the underlay NIC and VLAN |
| `A05_NETWORK` / `A05_NAMESPACE` | `amber-net` / `lab-a05-amber` | The CUDN and the CNF's namespace |
| `A05_SUBNET` / `A05_MTU` | `198.51.100.0/24` / `1400` | The CUDN's subnet and MTU |
| `A05_VPN` / `A05_RD` | `amber` / `200` | L3VPN (VRF) name and the RD/route-target number |
| `A05_PE_ASN` | `64498` | The PE's ASN (differs from `CLUSTER_BGP_ASN` and `CLUSTER_ROUTER_BGP_ASN`) |
| `A05_HOST_CIDR` / `A05_PE_HOST_PEER` | `192.0.2.0/28` / `192.0.2.1` | The veth subnet between the host VRF and the PE, and the PE's address on it |
| `A05_TEP_CIDR` / `A05_LOCATOR` | `2001:db8:fe::/64` / `2001:db8:32::/48` | The PE's tunnel endpoint range and uSID locator |
| `A05_ISIS_NET` | `49.0001.0002.0003.0004.00` | The PE's IS-IS NET |
| `A05_FABRIC_LOOPBACK` | `2001:db8:ff::1` | The fabric router's loopback (BGP peer) |
| `A05_TEST_IMAGE` | UBI 9 python-311 | CNF image |
| `A05_ROUTER_*`, `A05_EXTERNAL_*`, `A05_LAN_GATEWAY*` | (router script only) | See the header of `router/srv6-pe.sh` |
| `A05_ROUTER_SSH` / `A05_CLIENT_SSH` | optional | Where the router runs (router script and fabric checks in verify), and a LAN client for the LAN check |

## Run it

```bash
bin/labs env a05-srv6-l3vpn >> envs/local.env   # once: then fill in anything marked required
labs/a05-srv6-l3vpn/router/srv6-pe.sh show   # review the router commands
labs/a05-srv6-l3vpn/router/srv6-pe.sh apply  # router side
bin/labs deploy a05-srv6-l3vpn               # cluster side (cluster-admin)
bin/labs verify a05-srv6-l3vpn               # PE, sessions, routes, traffic both ways
bin/labs learn a05-srv6-l3vpn
labs/a05-srv6-l3vpn/router/srv6-pe.sh status

bin/labs destroy a05-srv6-l3vpn
labs/a05-srv6-l3vpn/router/srv6-pe.sh remove
```

## Talking points

- The PE lives on the node: one veth per VPN, no VLAN per tenant, no VXLAN. The fabric only sees IPv6 packets addressed to SIDs.
- uSID (`usid-f3216`): the destination address *is* the instruction. With the default locator `2001:db8:32::/48`, a SID such as `2001:db8:32:e000::` means "this node, decapsulate into VRF amber" (End.DT46).
- The CNF's network is its own VRF on the node. Routes from the fabric (including a default route) land only there and never in the host's main table.
- Both directions through the firewall: the fabric router's VRF has a default route via the gateway, and the gateway learns the CNF prefix from the router. A stateful firewall sees whole flows.

## Limits

- OpenPERouter is upstream and early (v0.3.0, `v1alpha1`), not a Red Hat product.
- The helper DaemonSet covers two things OpenPERouter leaves to the host: creating the underlay VLAN, and binding the veth to the CUDN's VRF.
- The fabric router's config is running-only. Run `router/srv6-pe.sh apply` again after a reboot or an FRR restart.
- With `rp_filter` on, set it to 0 on the fabric router's VRF (the script does), because decapsulated packets enter through the VRF device.
