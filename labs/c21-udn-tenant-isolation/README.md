# c21 - Tenant isolation with primary user-defined networks

**Catalog:** C-21 (tenant / app isolation), A-11 (overlapping IPs per tenant) · **Topology:** SNO · **Fabric:** none

## The ask
**Persona:** platform administrator
> "Team A's workloads must never see team B's, like separate overlay segments
> on my current SDN. And some teams want to bring their own addressing, even if
> it overlaps."

## Equivalent on an on-premises hypervisor
One SDN overlay segment (with its own tenant router) per team, with a
distributed firewall keeping them apart.

## What this lab builds

```mermaid
flowchart LR
  subgraph A["namespace lab-c21-tenant-a"]
    direction TB
    netA[["UDN tenant-net · Layer2 primary · 192.0.2.0/24"]]
    ca(client) -->|"curl web:8080"| svcA{{"Service web"}} --> sa(server)
  end
  subgraph B["namespace lab-c21-tenant-b"]
    direction TB
    netB[["UDN tenant-net · Layer2 primary · 192.0.2.0/24"]]
    cb(client) -->|"curl web:8080"| svcB{{"Service web"}} --> sb(server)
  end
  ca -. "pod IP or Service IP: no path" .-x sb
```

Each namespace gets a **primary** `UserDefinedNetwork`, so every pod (or VM) in
it is attached to that network instead of the cluster default network. Both
networks use the same subnet on purpose.

### What a packet sees

```mermaid
sequenceDiagram
  participant C as tenant-a client<br/>192.0.2.3
  participant N as tenant-a network<br/>(OVN logical switch)
  participant S as tenant-a server<br/>192.0.2.5
  C->>N: GET http://192.0.2.5:8080 (via ovn-udn1, default route)
  N->>S: delivered on tenant-a's switch
  S-->>C: "tenant-a"
  C->>N: GET http://192.0.2.4:8080 (tenant-b's server address)
  Note over N: 192.0.2.4 is looked up on tenant-a's switch only.<br/>No route to tenant-b exists.
  N--xC: no answer (or one of tenant-a's own pods)
```

Addresses are examples; `labs topology c21-udn-tenant-isolation` shows yours.

## Requirements
- OpenShift 4.18 or later with OVN-Kubernetes. Works on a single-node cluster.
- No operators, no fabric, no node network changes.

## Run it
```bash
bin/labs env c21-udn-tenant-isolation >> envs/local.env   # once: then fill in anything marked required
bin/labs info c21-udn-tenant-isolation  # what will be created
bin/labs deploy c21-udn-tenant-isolation
bin/labs verify c21-udn-tenant-isolation
bin/labs destroy c21-udn-tenant-isolation
```

## Learn it

```bash
bin/labs deploy c21-udn-tenant-isolation --step  # pause after each stage, with an explanation
bin/labs topology c21-udn-tenant-isolation       # live networks, pods and interfaces
bin/labs learn c21-udn-tenant-isolation          # 7-step guided walkthrough: predict, run, notice
```

## What to look at
```bash
oc get userdefinednetwork -A
oc get pod server -n lab-c21-tenant-a -o json \
  | jq '.metadata.annotations["k8s.v1.cni.cncf.io/network-status"] | fromjson'
oc rsh -n lab-c21-tenant-a client curl -s http://web:8080/
```
The network-status annotation shows the pod's `ovn-udn1` interface on the
tenant network.

## Talking points
- Isolation is a property of the network itself, not of a policy someone can
  forget to write. NetworkPolicy still works *inside* a tenant.
- Overlapping CIDRs are allowed, which helps with M&A, lab-as-a-service, and
  "bring your own addressing".
- Services keep working inside a tenant; the other tenant can't reach them.
- The same `UserDefinedNetwork` serves VMs, which is the basis for IP
  persistence across live migration (Layer2 topology).

## Limitations and gotchas
- A UDN can't be added to a namespace that already has pods, and UDNs can't be
  edited after creation. Plan networks up front (catalog G-01).
- DNS returns the pod's default-network address, and kubelet probes run over the
  default network (catalog G-02).
- Primary Layer2 UDNs don't support Routes or multicast (catalog G-03).

## References
- OpenShift Container Platform 4.22, *Multiple networks*: "About user-defined
  networks" (docs.redhat.com).
