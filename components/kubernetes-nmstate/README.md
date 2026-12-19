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

### A spare NIC as the trunk

If `br-ex` sits on a VLAN subinterface, or you'd rather keep lab VLANs off the
cluster's uplink, put a new OVS bridge on a spare NIC that the switch trunks,
and map it instead. The NIC must have no address and no other configuration;
nmstate moves it into the bridge. Replace `eth1` with your NIC:

```bash
oc apply -f - <<'YAML'
apiVersion: nmstate.io/v1
kind: NodeNetworkConfigurationPolicy
metadata:
  name: physnet-trunk-eth1
spec:
  nodeSelector:
    node-role.kubernetes.io/worker: ""
  desiredState:
    interfaces:
      - name: br-trunk
        type: ovs-bridge
        state: up
        bridge:
          # OVN adds a patch port to the bridge for each Localnet network;
          # without this, nmstate treats it as unwanted on every re-apply.
          allow-extra-patch-ports: true
          options:
            stp: false
          port:
            - name: eth1
    ovn:
      bridge-mappings:
        - localnet: physnet-trunk
          bridge: br-trunk
          state: present
YAML
```

Undo it in the reverse order: set the mapping and the bridge to
`state: absent` in the same policy, apply it, then delete the policy.
