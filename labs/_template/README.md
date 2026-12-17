# __LAB_ID__

## The ask
**Persona:** administrator | developer | user
> "Quote the request in the persona's own words."

## Equivalent on an on-premises hypervisor
What they do today, if this is a parity lab. Describe it generically (virtual
switch, VLAN-backed VM network, distributed firewall, SDN overlay); don't name
vendor products.

## What this lab builds
Short description, then a Mermaid diagram (renders on GitHub and in most
Markdown viewers). Use documentation addresses only.

```mermaid
flowchart LR
  subgraph NS["namespace lab-__LAB_ID__"]
    a(workload A) --> b(workload B)
  end
```

Optional: a `sequenceDiagram` showing what a packet sees, when the path is the
lesson.

## Requirements
Topology, operators, components, and profile variables (see `labs info __LAB_ID__`).

## Run it
```bash
bin/labs env __LAB_ID__ >> envs/local.env   # once: then fill in anything marked required
bin/labs info __LAB_ID__
bin/labs deploy __LAB_ID__
bin/labs verify __LAB_ID__
bin/labs destroy __LAB_ID__
```

## Fabric router (only if `fabric` isn't `none`)
If the lab needs a router outside the cluster, ship `router/<name>.sh` with
`show|apply|remove|status` that configures only this lab's part of an FRR host,
list its extra variables in its header, and point readers to
[docs/fabric-router.md](../../docs/fabric-router.md) for installing FRR and
`router/base.sh`.

## Learn it
```bash
bin/labs deploy __LAB_ID__ --step  # explanation after each stage
bin/labs topology __LAB_ID__       # live networks, pods and interfaces
bin/labs learn __LAB_ID__          # guided walkthrough (learn/walkthrough.yml)
```

## What to look at
Commands that show the interesting state.

## Talking points
- …

## Limitations and gotchas
- …

## References
- OpenShift documentation links (docs.redhat.com only)
