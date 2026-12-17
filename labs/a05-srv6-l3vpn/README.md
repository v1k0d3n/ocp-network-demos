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

- **Cluster-admin.** Install `components/openperouter`. The lab also runs a privileged helper in `openperouter-system`.
- **A dedicated underlay VLAN** on a NIC that nothing else uses (`A05_UNDERLAY_PARENT`), carried only to the fabric router:
  - No gateway, DHCP or RA on it. It is a private link.
  - Jumbo frames end to end (`A05_UNDERLAY_MTU`): SRv6 adds 40+ bytes.
  - The node only routes on it and sends no BPDUs, so spanning tree is unaffected.
- **Fabric router.** FRR 10.x with isisd (installing FRR on Fedora: [docs/fabric-router.md](../../docs/fabric-router.md)): `router/srv6-pe.sh` starts isisd if the FRR service didn't. The locator must sit in the same /32 uSID block as `A05_LOCATOR`.
- **Kernel.** OpenPERouter recommends 5.18+. RHEL 9's 5.14 has the needed SRv6 behaviors backported (H.Encaps.Red, End.DT4/DT46, uSID next-csid).
- **For the LAN path through a firewall**, the gateway must:
  - learn `A05_SUBNET` from the fabric router (BGP, and allow it in any import filter), and
  - permit the traffic.

## Talking points

- The PE lives on the node: one veth per VPN, no VLAN per tenant, no VXLAN. The fabric only sees IPv6 packets addressed to SIDs.
- uSID (`usid-f3216`): the destination address *is* the instruction. with the default locator `2001:db8:32::/48`, `2001:db8:32:e000::` means "this node, decapsulate into VRF amber" (End.DT46).
- The CNF's network is its own VRF on the node. Routes from the fabric (including a default route) land only there and never in the host's main table.
- Both directions through the firewall: the fabric router's VRF has a default route via the gateway, and the gateway learns the CNF prefix from the router. A stateful firewall sees whole flows.

## Limits

- OpenPERouter is upstream and early (v0.3.0, `v1alpha1`), not a Red Hat product.
- The helper DaemonSet covers two things OpenPERouter leaves to the host: creating the underlay VLAN, and binding the veth to the CUDN's VRF.
- The fabric router's config is running-only. Run `router/srv6-pe.sh apply` again after a reboot or an FRR restart.
- With `rp_filter` on, set it to 0 on the fabric router's VRF (the script does), because decapsulated packets enter through the VRF device.
