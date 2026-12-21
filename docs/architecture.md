# Architecture

## Pieces

| Piece | What it is |
|---|---|
| `bin/labs` | The only entry point: menu, list, info, env, render, export, plan, deploy, learn, topology, verify, status, destroy, inventory, new, doctor, bootstrap, token (`labs --help`). |
| Labs | Self-contained folders of plain Kustomize plus metadata (`lab.yml`). |
| Environment profile | `envs/<name>.env`: every cluster-specific value. Never committed. |
| Bootstrap | Admin-only, once per cluster: `lab-system`, the `lab-runner` ServiceAccount, RBAC, admission guardrail. |
| Components | Admin-only shared setup: operators, FRR route advertisements, OpenPERouter; the in-cluster lab fabric is a design stub. |
| Runner image | All labs and the cluster-side tools in one image, run locally or in-cluster. Router scripts run from a checkout. |

## Deploy flow

```
labs deploy <id>
  -> load profile (envs/local.env or OND_ENV)
  -> log in (kubeconfig, in-cluster ServiceAccount, or OND_API + OND_TOKEN_FILE)
  -> pre-flight (OCP version, node count, operators) from lab.yml
  -> for each stage (skipping any whose `when:` is empty):
                     kustomize build -> substitute ${VARS} -> add labels
                     -> server-side apply -> oc wait ...
  -> record run in lab-system/run-<id>
```

## Two privilege tiers

1. **Bootstrap (cluster-admin, once):** installs operators and components and
   creates the scoped runner identity.
2. **Lab runner (day to day):** the `lab-runner` ServiceAccount.
   - RBAC grants only the resource types labs use (networks, policies, VMs,
     MetalLB/FRR CRs, test pods). No operator installs, MachineConfigs, SCCs,
     RBAC or CRDs.
   - A `ValidatingAdmissionPolicy` (only for this ServiceAccount) requires the
     `ocp-network-demos/managed` label on everything it writes, forbids touching
     objects without that label, and confines it to `lab-*` namespaces (plus
     `openshift-frr-k8s` and `metallb-system`, where FRR-K8s and MetalLB CRs
     must live).
   - Labs that use OpenPERouter (`a05-srv6-l3vpn`) need cluster-admin: they
     write into `openperouter-system` and run a privileged DaemonSet there,
     which the runner's RBAC and admission policy don't allow.

Users get a time-limited token for the runner (`labs token`) instead of their
own admin credentials.

Caveat: some labs create NodeNetworkConfigurationPolicies, which change node
networking. NMState rolls back failed changes, but a valid-yet-wrong policy can
still disrupt a node. Keep node-level changes in components or the fabric
where possible, and use lab clusters only.

## Ways to run

| Mode | How | Rights |
|---|---|---|
| Local tools | `bin/labs …` with your kubeconfig | Your own |
| Local, scoped | `OND_API=… OND_TOKEN_FILE=… bin/labs …` | lab-runner |
| Runner image | `podman run … ocp-network-demos` with a token file | lab-runner |
| In-cluster | `oc apply -k bootstrap/in-cluster-runner`, then `oc rsh -n lab-system deploy/lab-runner labs` | lab-runner |

## Fabric

**Today:** labs with `fabric: router`, `evpn` or `srv6` use a BGP router outside
the cluster. Any router you can configure works; for an FRR host you install,
`router/base.sh` prepares it and each lab's `labs/<id>/router/*.sh` configures
only that lab's part (`show|apply|remove|status`, running config only). See
[fabric-router.md](fabric-router.md).

**Planned:** privileged lab infrastructure inside VMs on OpenShift
Virtualization: an FRR "ToR" router and an "outside" client, both configured by
cloud-init, and optionally a containerlab host for spine-leaf or EVPN fabrics.
See `components/fabric-router/README.md`.
