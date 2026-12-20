# The fabric router: an FRR host for the BGP labs

Several labs need a router outside the cluster that speaks BGP (and, for some
labs, EVPN or SRv6) with the nodes. Any router that can be configured to match
works. If you don't have one, a Fedora host (VM or bare metal) running
[FRR](https://frrouting.org) does the job, and each lab ships a script that
configures **only that lab's part** of it.

You install FRR yourself, once. The repo never installs packages; it only
configures FRR and the kernel, and every script can show what it will do before
doing it and undo it afterwards (see [Persistence and undo](#persistence-and-undo)
for two shared pieces).

```mermaid
flowchart LR
  subgraph cluster["OpenShift"]
    node["node<br/>FRR-K8s · CLUSTER_BGP_ASN"]
  end
  subgraph host["Fedora host · FRR"]
    base["router/base.sh<br/>BGP instance · CLUSTER_ROUTER_BGP_ASN"]
    lab["labs/&lt;id&gt;/router/*.sh<br/>one lab's neighbors, VRFs, test host"]
  end
  node -- "eBGP / EVPN / SRv6" --- host
  lan["LAN / firewall (optional)"] --- host
```

## 1. Install FRR (Fedora)

Use a current Fedora release: a05 needs FRR 10.x for SRv6, and the other labs
also work with 9.x. `router/base.sh check` reports the version you have.

```bash
sudo dnf install -y frr iproute python3 curl
# Turn on the daemons the labs use; zebra always runs.
sudo sed -i 's/^bgpd=no/bgpd=yes/; s/^isisd=no/isisd=yes/' /etc/frr/daemons
sudo systemctl enable --now frr
sudo vtysh -c 'show version'
```

Then on the host:

- **Network placement.** The host needs an address on a subnet the nodes can
  reach (the same subnet is simplest: the labs use single-hop eBGP). For a05,
  it also needs a NIC (or a VLAN on one) that carries the lab's private underlay
  VLAN to the nodes.
- **Firewall.** Allow BGP (TCP 179) from the nodes, and VXLAN (UDP 4789) for the
  EVPN labs. Routed lab traffic crosses the host as well. On a host dedicated
  to the labs, the simplest choice is to stop firewalld:
  `sudo systemctl disable --now firewalld`.
- **Kernel modules.** `vrf`, `vxlan` and `bridge` (VRF and EVPN labs). If
  `router/base.sh check` reports one missing, `sudo dnf install -y kernel-modules`
  and reboot.
- **Access.** The scripts run on your workstation and reach the host over SSH
  (`*_ROUTER_SSH=user@host`), or run on the host itself when that variable is
  empty. Either way they need passwordless sudo there, because they run `vtysh` and
  `ip` as root. On a lab-only host:
  `echo "$USER ALL=(ALL) NOPASSWD: ALL" | sudo tee /etc/sudoers.d/ond-lab`

## 2. Prepare the BGP instance: `router/base.sh`

Set these in `envs/local.env`:

| Variable | Meaning |
|---|---|
| `CLUSTER_ROUTER_BGP_ASN` | The FRR host's ASN (different from `CLUSTER_BGP_ASN`: the labs use eBGP) |
| `CLUSTER_BGP_ASN` | The cluster's ASN (checked by `check`, not configured) |
| `FABRIC_ROUTER_SSH` | `user@host` of the FRR host; empty to run on it directly |
| `FABRIC_ROUTER_ID` | Optional BGP router-id: an IPv4 address of the host |

```bash
router/base.sh check    # read-only preflight: FRR version, daemons, modules, sudo, ASN
router/base.sh show     # what apply would run
router/base.sh apply    # forwarding on + router bgp CLUSTER_ROUTER_BGP_ASN
```

`apply` turns on IPv4 and IPv6 forwarding (saving the old values), and creates
the BGP instance with two settings every lab script relies on:
`no bgp ebgp-requires-policy` (FRR otherwise drops eBGP routes that have no
policy) and `no bgp default ipv4-unicast` (each lab activates only the address
families it needs). If FRR already runs a BGP instance, `check` tells you its
ASN; use that one.

## 3. Configure a lab's part

Each script takes `show | apply | remove | status`, reads the same
`envs/local.env` as the lab, and changes FRR's **running** config only.

| Lab | Router script | Extra variables (in `envs/local.env`) | What it adds to the router |
|---|---|---|---|
| `c02-localnet-vlan` | none | | Needs only a gateway on the VLAN (`C02_GATEWAY_IP`), no BGP |
| `c04-linux-bridge-vlan` | none | | Needs only a gateway on the VLAN (`C04_GATEWAY_IP`), no BGP |
| `c21-udn-tenant-isolation` | none | | No external router |
| `c33-egress-control` | `labs/c33-egress-control/router/echo-server.sh` | `C33_ECHO_SSH`, `C33_ECHO_PORT` | Nothing in FRR: a plain test host. Starts a transient HTTP echo server (`ond-c33-echo`) that replies with the caller's source address; any Linux host works |
| `a01-bgp-route-advertisements` | none | `A01_ROUTER_ADDRESS`/`A01_ROUTER_ASN` = the router | A default-VRF eBGP neighbor per node that accepts the network's slices and the EgressIP /32s: the same neighbor c30's `bgp-peer.sh` adds, so a router already set up for c30 needs nothing more |
| `a02-vrf-lite` | `labs/a02-vrf-lite/router/vrf-lite.sh` | `A02_ROUTER_PARENT`, `A02_ROUTER_SSH`, optional `A02_ROUTER_TABLE_A/_B`, `A02_ROUTER_VIA_DEFAULT` | Per tenant a VRF, a VLAN interface in it and a BGP instance in that VRF with the node as neighbor; optionally connects each VRF to the default VRF so a firewall can sit between tenants |
| `c30-metallb-bgp` | `labs/c30-metallb-bgp/router/bgp-peer.sh` | `C30_NODE_ADDRESSES`, `C30_ROUTER_SSH`; `C30_ROUTER_ADDRESS`/`C30_ROUTER_ASN` = this host | An IPv4 eBGP neighbor per node that accepts the network's prefix and the VIPs |
| `a04-evpn-mac-vrf` | `labs/a04-evpn-mac-vrf/router/evpn-peer.sh` | `A04_NODE_ADDRESSES`, `A04_ROUTER_SSH` | EVPN neighbors, a bridge and VXLAN device for the VNI, a test host on the stretched segment |
| `a03-evpn-ip-vrf` | `labs/a03-evpn-ip-vrf/router/evpn-ip-vrf.sh` | `A03_NODE_ADDRESSES`, `A03_ROUTER_SSH` | EVPN neighbors, one VRF and L3VNI per tenant, a routed test host behind each |
| `a05-srv6-l3vpn` | `labs/a05-srv6-l3vpn/router/srv6-pe.sh` | `A05_ROUTER_*`, `A05_EXTERNAL_*`, optional `A05_LAN_GATEWAY*` (see the script's header) | Underlay VLAN, IS-IS, SRv6 locator, VPNv4 peer group, the L3VPN's VRF and a test host |

The order is: run the router script's `apply`, then `labs deploy <id>`, then
`labs verify <id>` (the sessions come up whichever side is first). Each
script's header lists its variables in full.

## Persistence and undo

- **Running config only.** Nothing is saved to `/etc/frr/frr.conf`, and the
  kernel devices the scripts create (VRFs, VXLAN devices, test hosts in network
  namespaces) do not survive a reboot. After a reboot or an FRR restart, run each
  lab's `apply` again; they are idempotent.
- **Saving.** `sudo vtysh -c 'write memory'` saves the FRR part, but the
  kernel devices still need `apply` after a reboot.
- **Undo.** Run each lab's `remove` first, then `router/base.sh remove`. It
  restores forwarding and deletes the BGP instance only if no lab config is left
  in it. Two exceptions: a03's `remove` leaves the EVPN neighbors it shares with
  a04, and a04's `remove` deletes them (and leaves `advertise-all-vni`). Remove
  a03 before a04; if only a03 was deployed, delete its node neighbors by hand
  before `router/base.sh remove`.
- **Shared routers.** If the FRR host also carries config you made by hand, do
  not restart or reload FRR to undo a lab: an unsaved running config would be
  lost with it. Use the scripts' `remove`.
