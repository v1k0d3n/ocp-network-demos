# kubernetes-nmstate

Installs the Kubernetes NMState Operator. After the CSV reports `Succeeded`,
create the instance (an admin step):

```bash
oc apply -f - <<'YAML'
apiVersion: nmstate.io/v1
kind: NMState
metadata:
  name: nmstate
YAML
```

## OVN bridge mapping for Localnet labs

Localnet networks (for example `c02-localnet-vlan`) need an OVN bridge mapping
on the nodes: a name for "the physical network behind this OVS bridge". Create
it once, as an admin. This example maps `CLUSTER_PHYSNET_NAME` from
`envs/example.env` onto the cluster's own uplink bridge, `br-ex`, so VLANs
trunked to that uplink become available to Localnet networks:

```bash
oc apply -f - <<'YAML'
apiVersion: nmstate.io/v1
kind: NodeNetworkConfigurationPolicy
metadata:
  name: physnet-trunk-mapping
spec:
  nodeSelector:
    node-role.kubernetes.io/worker: ""
  desiredState:
    ovn:
      bridge-mappings:
        - localnet: physnet-trunk
          bridge: br-ex
          state: present
YAML
```

Use your profile's values for `localnet` and `bridge`. Check the result with:

```bash
oc get nnce
oc get nns -o json | jq '.items[] | {node: .metadata.name, mappings: .status.currentState.ovn["bridge-mappings"]}'
```

The switch ports behind the bridge must trunk every VLAN you want to use.
If `br-ex` was installed on a VLAN subinterface (for example `bond0.100`), it
only carries that one VLAN: don't map tagged Localnet networks onto it.
Putting the parent bond on a second OVS bridge instead can cut the node's own
connection, so plan that change with a console or out-of-band access.
Mapping onto `br-ex` shares the cluster's uplink; for a dedicated NIC or bond,
see pattern `c03-localnet-dedicated-uplink` in `docs/patterns.md`.
