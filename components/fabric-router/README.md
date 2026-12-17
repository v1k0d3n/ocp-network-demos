# fabric-router (design stub)

Goal: a self-contained "top of rack" so BGP, VRF-lite and EVPN labs need no
external network gear.

Planned design (to be validated):

1. An NMState policy creates an OVS bridge with **no physical uplink** plus a
   host interface (and VLAN sub-interfaces) that FRR-K8s peers over.
2. A bridge mapping plus a Localnet `ClusterUserDefinedNetwork` exposes a VLAN
   trunk on that bridge to the `lab-fabric` namespace.
3. An FRR router VM (Fedora, configured entirely by cloud-init from profile
   variables) attaches to the trunk and peers with the cluster.
4. An "outside client" VM behind the router plays the external world for
   EgressIP, MetalLB and route-advertisement tests.
5. Optional: a containerlab host VM behind the router for spine-leaf / EVPN
   fabrics (FRR or SONiC), keeping all privileged tooling inside a VM.

The same labs can target a physical router instead by changing the profile.

Until this exists, use an FRR host you install and prepare with
`router/base.sh`; see [docs/fabric-router.md](../../docs/fabric-router.md).
