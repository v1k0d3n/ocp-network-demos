# c33-egress-control: Fixed egress source IP and destination allowlist

**Catalog:** C-33, C-34 · **Topology:** SNO · **Fabric:** none (an echo server outside the cluster)

## The ask
**Persona:** security administrator

> "Our perimeter firewall allows this application's servers by source address,
> and audit wants to trace every outbound connection back to a team. When the
> VMs move to OpenShift, I need one known source address per tenant, and I need
> them to reach only the destinations we approved."

## Equivalent on an on-premises hypervisor
Source NAT rules on the edge gateway that give each application's VMs a fixed
outbound address, plus outbound rules on the distributed firewall that allow
only the approved destinations.

## What this lab builds

A primary **Layer3** `ClusterUserDefinedNetwork` with a VM and a pod on it, and
two objects selected by the namespace:

- an **`EgressIP`**: everything in the namespace leaves the cluster with source
  `C33_EGRESS_IP`, an address on the node's own subnet, held by an
  egress-assignable node;
- an **`EgressFirewall`** (always named `default`): cluster DNS,
  `C33_ALLOWED_CIDR` and `C33_ALLOWED_FQDN` are allowed, everything else outside
  the cluster is denied.

An echo server outside the cluster replies with the source address it sees.

```mermaid
flowchart LR
  subgraph NS["namespace C33_NAMESPACE · network C33_NETWORK (Layer3 primary, C33_SUBNET)"]
    vm["VM C33_VM_NAME<br/>web :8080, /fetch?url="]
    client(["pod client"])
  end
  efw{{"EgressFirewall default<br/>allow DNS, C33_ALLOWED_CIDR, C33_ALLOWED_FQDN<br/>deny every other IPv4 destination"}}
  subgraph node["egress-assignable node"]
    snat["EgressIP C33_EGRESS_IP<br/>(SNAT, answers ARP)"]
  end
  echo["echo server<br/>C33_ECHO_URL<br/>(inside C33_ALLOWED_CIDR)"]
  blocked["C33_BLOCKED_URL<br/>(not listed)"]
  client -- "in-network: not filtered" --- vm
  vm --> efw
  client --> efw
  efw -- "allowed" --> snat
  snat -- "source = C33_EGRESS_IP" --> echo
  efw -. "denied: dropped" .-x blocked
```

| Stage | Creates | Why it's separate |
|---|---|---|
| `10-network` | namespace `C33_NAMESPACE` (labels `network=C33_NETWORK` and `k8s.ovn.org/primary-user-defined-network`), `ClusterUserDefinedNetwork` `C33_NETWORK` (Layer3, Primary, `C33_SUBNET`, /`C33_HOST_SUBNET` per node) | A primary network must exist before anything starts in the namespace |
| `20-egress` | `EgressIP` `C33_NETWORK-egress` (namespaceSelector `network=C33_NETWORK`), `EgressFirewall` `default` in `C33_NAMESPACE` | The controls are in place before the first workload sends a packet |
| `30-workloads` | VM `C33_VM_NAME` (web server on 8080), pod `client` | Workloads. Neither mentions an address or a rule: the namespace does |

The VM's web server makes the VM itself originate traffic, so you can test the
VM's egress from the client pod without logging in to the guest:

| Path | Answer |
|---|---|
| `/` | the VM's name |
| `/fetch?url=<url>` | the VM fetches `<url>`: the body, `HTTP <code>` if the server answered with an error, or `unreachable` |

### What a packet sees

```mermaid
sequenceDiagram
  participant P as pod client / VM C33_VM_NAME<br/>(C33_SUBNET)
  participant O as OVN-Kubernetes<br/>EgressFirewall, then EgressIP
  participant N as egress node<br/>(holds C33_EGRESS_IP)
  participant E as echo server<br/>(C33_ECHO_URL)
  participant B as C33_BLOCKED_URL
  P->>O: GET C33_ECHO_URL (source: its C33_SUBNET address)
  Note over O: destination in C33_ALLOWED_CIDR: allow
  O->>N: steer to the node holding the EgressIP
  N->>E: SNAT: source = C33_EGRESS_IP
  E-->>N: "C33_EGRESS_IP" (to an address the node answers ARP for)
  N-->>P: reply, translated back
  P->>O: GET C33_BLOCKED_URL
  Note over O: no allow rule matches, the IPv4 deny-all does: dropped<br/>(the request times out; it never reaches the wire)
```

## Requirements
- OpenShift 4.18 or later with OVN-Kubernetes, and OpenShift Virtualization.
  Tested on 4.22, single node.
- At least one node labeled `k8s.ovn.org/egress-assignable` (cluster-admin,
  once): `oc label node <node> k8s.ovn.org/egress-assignable=""`
- `C33_EGRESS_IP`: a free address on that node's own subnet, outside any DHCP
  pool. The node answers ARP for it; no routing change anywhere.
- An echo server outside the cluster, inside `C33_ALLOWED_CIDR`, that the node
  can reach. `router/echo-server.sh` starts one on any Linux host with python3
  and systemd; this is a plain test host, not a BGP router (the fabric router
  host from [docs/fabric-router.md](../../docs/fabric-router.md) is convenient).
  If that host runs a firewall, allow TCP `C33_ECHO_PORT` from the node subnet.
- `C33_BLOCKED_URL`: a destination outside the allowlist that is up and
  reachable from the cluster without the EgressFirewall. A second address of
  the echo host works well: same server, same port, only the destination
  address differs.
- `EgressIP` is cluster-scoped and so needs cluster-admin; the scoped
  lab-runner token is not enough for this lab.

## Variables
Set these in `envs/local.env`. All defaults are documentation values.

| Variable | Default | Meaning |
|---|---|---|
| `C33_EGRESS_IP` | **required** | The namespace's source address outside the cluster (on the node subnet) |
| `C33_ECHO_URL` | **required** | Echo server URL, inside `C33_ALLOWED_CIDR` |
| `C33_NETWORK` / `C33_NAMESPACE` / `C33_VM_NAME` | `lab-c33-net` / `lab-c33-egress` / `lab-c33-vm-01` | Network (also names the EgressIP `C33_NETWORK-egress`), namespace and VM |
| `C33_SUBNET` / `C33_HOST_SUBNET` | `198.51.100.0/24` / `26` | Network subnet and each node's slice; never seen outside the cluster |
| `C33_MTU` | `1400` | Network MTU |
| `C33_ALLOWED_CIDR` | `203.0.113.0/24` | Destination the EgressFirewall allows |
| `C33_ALLOWED_FQDN` | `www.example.com` | DNS name the EgressFirewall also allows |
| `C33_DNS_SERVICE_IP` | `172.30.0.10` | The cluster DNS Service (`oc get service dns-default -n openshift-dns`), allowed on port 53 |
| `C33_BLOCKED_URL` | `http://192.0.2.1/` | A reachable destination that is not listed; must be blocked |
| `C33_ECHO_PORT` | `8088` | Port `router/echo-server.sh` listens on |
| `C33_VM_IMAGE` / `C33_TEST_IMAGE` | Fedora container disk / UBI 9 python | VM disk (needs python3), test pod image (needs curl) |
| `C33_ECHO_SSH` | (echo script and verify only) | `user@host` of the echo host, or `local`; verify uses it to check that `C33_BLOCKED_URL` is up outside the cluster |

## Run it
```bash
bin/labs env c33-egress-control >> envs/local.env   # once: then fill in anything marked required
labs/c33-egress-control/router/echo-server.sh show    # what will run on the echo host
labs/c33-egress-control/router/echo-server.sh apply   # start the echo server
bin/labs info c33-egress-control
bin/labs deploy c33-egress-control
bin/labs verify c33-egress-control
labs/c33-egress-control/router/echo-server.sh status  # the source addresses the echo server saw
bin/labs destroy c33-egress-control
labs/c33-egress-control/router/echo-server.sh remove
```

## Learn it

```bash
bin/labs deploy c33-egress-control --step  # pause after each stage, with an explanation
bin/labs topology c33-egress-control       # live networks, pods and interfaces
bin/labs learn c33-egress-control          # 7-step guided walkthrough: predict, run, notice
```

In the web console: **? (Help) > Quick Starts**, search for "c33".

## What to look at
```bash
oc get egressip lab-c33-net-egress                # which node holds the address
oc get egressfirewall default -n lab-c33-egress -o yaml
oc exec -n lab-c33-egress client -- curl -s http://203.0.113.10:8088/      # prints the EgressIP
oc get vmi lab-c33-vm-01 -n lab-c33-egress -o jsonpath='{.status.interfaces[0].ipAddress}'
oc exec -n lab-c33-egress client -- curl -s 'http://<VM address>:8080/fetch?url=http://203.0.113.10:8088/'
labs/c33-egress-control/router/echo-server.sh status    # the echo server's log: one source for the tenant
```

## Talking points
- **Use cases.** Firewall allowlists by source IP; a stable source IP per
  namespace; auditing traffic back to a tenant. The echo server's log shows
  the last one: every request from the namespace, VM or pod, carries the same
  source.
- **Per namespace, not per workload.** Neither the VM nor the pod mentions the
  address; the namespace label selects them. Add a `podSelector` to split it,
  for example one EgressIP for VMs and another for pods (match on a label the
  VMs' pods carry, such as `vm.kubevirt.io/name`).
- **The address lives on the node subnet.** OVN-Kubernetes adds it to an
  egress-assignable node and that node answers ARP for it, so the upstream
  network needs no change. With several assignable nodes, it moves when its
  node fails.
- **Allowlist, then deny.** EgressFirewall rules are evaluated in order and
  the first match wins; the deny-all goes last. Destinations can be CIDRs,
  DNS names (OVN-Kubernetes resolves them and follows changes) or node
  selectors, optionally limited to ports.
- **Only traffic leaving the network is filtered.** The client pod still
  reaches the VM with the deny-all in place.
- **Two controls, two questions.** The EgressFirewall decides *whether* a
  packet may leave; the EgressIP decides *what source* it carries when it does.
  The perimeter firewall can then keep its allowlist by source address.
- **Beyond the node subnet.** The slides' architecture also advertises
  EgressIPs over BGP: a `RouteAdvertisements` with `advertisements:
  [PodNetwork, EgressIP]` announces each /32 from the node that holds it, so
  return traffic routes back even when the address isn't on the node subnet.
  Advertised EgressIPs go out on **all** BGP sessions the RouteAdvertisements
  selects. This lab keeps the address on the node subnet, so it needs no BGP.
- **Alternatives.** `EgressService` (Technology Preview) gives a
  LoadBalancer Service's backends its address as their source; or keep doing
  source NAT on the upstream firewall, which then sees only node addresses
  and cannot tell tenants apart.

## Limitations and gotchas
- **Layer3 primary networks only, among UDNs.** EgressIP doesn't support
  Layer2 user-defined networks, and isn't available for networks attached
  through VRF-Lite or EVPN.
- **Cluster DNS needs an allow rule on a primary UDN.** The cluster DNS
  Service lives on the default network, which the EgressFirewall treats as
  outside for a UDN namespace. Without the port 53 rule to
  `C33_DNS_SERVICE_IP`, the deny-all also breaks name resolution (found while
  building this lab on 4.22).
- **DNS-name rules allow addresses, not names.** A `dnsName` rule allows the
  addresses the name resolves to; another site served from the same addresses
  (a CDN, a shared proxy) is allowed too.
- Denied traffic is dropped, not rejected: clients see a timeout.
- The deny-all in this lab covers IPv4 only, like the network. On a
  dual-stack network add an IPv6 deny-all as well.
- One EgressFirewall per namespace, and it must be named `default`.
- On one node there is nowhere to fail over to; with several egress-assignable
  nodes, the EgressIP moves when its node goes down.
- `router/echo-server.sh` runs a transient systemd unit (`ond-c33-echo`) that
  is gone after a reboot of the echo host; run `apply` again.

## References
- OpenShift Container Platform 4.22, *Networking*: configuring an egress IP
  address; configuring an egress firewall for a project (docs.redhat.com).
- OpenShift Container Platform 4.22, *Multiple networks*: user-defined
  networks and ClusterUserDefinedNetworks (docs.redhat.com).
