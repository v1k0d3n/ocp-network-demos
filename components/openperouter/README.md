# openperouter

Installs [OpenPERouter](https://openperouter.github.io/) v0.3.0 (upstream,
early: `v1alpha1` APIs, not a Red Hat product) into `openperouter-system`:
the CRDs, the controller and router DaemonSets, the node marker, and the
validating webhook. It uses the upstream CRI-O manifest, pinned to the tag,
plus a RoleBinding that gives the `controller` and `perouter` service accounts
the `privileged` SCC.

```bash
oc apply --server-side -k components/openperouter
oc get pods -n openperouter-system     # controller, router (one per node), nodemarker
```

The router pod runs FRR in a named network namespace on each node
(`/var/run/netns/perouter`). The `Underlay` resource moves a host network
device into that namespace, so the host no longer sees it: give it a NIC (or
a VLAN on a NIC) that nothing else uses.

Remove: `oc delete -k components/openperouter` (delete the labs' `Underlay`
and `L3VPN` resources first).
