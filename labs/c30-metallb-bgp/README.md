# c30-metallb-bgp: LoadBalancer VIPs for VMs on a CUDN (MetalLB BGP)

A VM on a routed user-defined network, reachable from outside two ways, over
**one** BGP session per node:

- **Via the VIP.** MetalLB assigns `C30_VIP` from a dedicated pool and announces it as a /32.
  The VIP follows the VM by name, so it stays the same when the VM's address changes.
- **Directly.** RouteAdvertisements announces each node's slice of the network, so the router
  can reach the VM's own address with no NAT.

```mermaid
flowchart LR
  client[client] --> router["upstream router<br/>C30_ROUTER_ADDRESS"]
  router -- "eBGP: VIP /32 + network slice" --- node
  subgraph node["OpenShift node · FRR-K8s"]
    svc["Service type LoadBalancer<br/>C30_VIP"] --> vm["VM C30_VM_NAME<br/>on C30_NETWORK (Layer3, primary)"]
  end
```

## What it builds

| Stage | Objects |
|---|---|
| `10-network` | Namespace, Layer3 primary CUDN, FRRConfiguration (neighbor = the router), RouteAdvertisements (PodNetwork, default VRF) |
| `20-vip` | IPAddressPool (`autoAssign: false`), BGPAdvertisement to the existing `C30_BGP_PEER` |
| `30-workloads` | VM with a web server on 8080, Service type LoadBalancer on port 80 (to the VM's 8080) selecting `vm.kubevirt.io/name` |

## Before you start

- OpenShift Virtualization (the workload is a VM), and `components/frr-route-advertisements`.
- MetalLB is installed with an instance, and a BGPPeer to the router already exists (`C30_BGP_PEER`).
  The lab only adds a pool and an advertisement for that peer.
- Route advertisements are enabled.
- The lab's FRRConfiguration and the BGPPeer describe the **same** neighbor. FRR-K8s merges them
  into one session, so the ASNs must match (`CLUSTER_BGP_ASN` = the BGPPeer's `myASN`).
- **The router must accept both prefixes.** If it filters what it imports, allow `C30_SUBNET`
  up to /`C30_HOST_SUBNET`, and `C30_VIP_POOL` up to /32. Otherwise the cluster announces
  both and nothing outside can reach them.
- **No router?** A Fedora host with FRR works: see [docs/fabric-router.md](../../docs/fabric-router.md), then
  `router/bgp-peer.sh` adds the nodes as neighbors (`C30_NODE_ADDRESSES`). Set
  `C30_ROUTER_ADDRESS`/`C30_ROUTER_ASN` to that host.

## Profile (`envs/local.env`)

| Variable | Default | Meaning |
|---|---|---|
| `C30_ROUTER_ADDRESS` | **required** | Upstream router the nodes peer with (default VRF) |
| `C30_ROUTER_ASN` | **required** | The router's ASN |
| `C30_BGP_PEER` | **required** | Existing MetalLB BGPPeer (in `metallb-system`) to the same router |
| `C30_NETWORK` / `C30_NAMESPACE` | `lime-net` / `lab-c30-lime` | Network name (also names the FRRConfiguration, RouteAdvertisements, pool and advertisement) and namespace |
| `C30_SUBNET` / `C30_HOST_SUBNET` | `198.51.100.0/24` / `26` | Network subnet and each node's slice |
| `C30_VIP_POOL` / `C30_VIP` | `203.0.113.96/28` / `203.0.113.100` | MetalLB pool for the lab and the Service's VIP |
| `C30_VM_NAME` / `C30_VM_IMAGE` | `lime-vm-01` / Fedora container disk | The VM behind the VIP (needs python3) |
| `C30_MTU` | `1400` | Network MTU |
| `C30_CLIENT_SSH` | (verify only) | `user@host` or `local`: a client routed through the router, to test both paths |
| `C30_NODE_ADDRESSES` / `C30_ROUTER_SSH` | (router script only) | The nodes' addresses, and where the FRR router runs |

## Run it

```bash
bin/labs env c30-metallb-bgp >> envs/local.env   # once: then fill in anything marked required
labs/c30-metallb-bgp/router/bgp-peer.sh show    # only with an FRR router: review
labs/c30-metallb-bgp/router/bgp-peer.sh apply   # add the nodes as neighbors
bin/labs deploy c30-metallb-bgp
bin/labs verify c30-metallb-bgp
labs/c30-metallb-bgp/router/bgp-peer.sh status  # the router's view, and the VIP from the router
bin/labs destroy c30-metallb-bgp
labs/c30-metallb-bgp/router/bgp-peer.sh remove
```

## Talking points

- MetalLB and route advertisements both write to FRR-K8s. Plan them together: one neighbor, one ASN, one session.
- A Layer3 network gives a VM a new address when it restarts (per-node slices). The VIP hides that; the direct path doesn't.
- The Service's endpoint shows the VM pod's default-network IP. OVN-Kubernetes delivers the traffic on the primary UDN.

## Limits

- One node here, so there's no ECMP across nodes; BFD isn't configured.
- `verify` checks the cluster side. Set `C30_CLIENT_SSH` to a host routed through the router (`user@host`, or `local` for the machine running verify) to also test both paths end to end.
