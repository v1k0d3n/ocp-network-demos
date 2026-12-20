# Lab contract

A lab is a directory `labs/<id>/` that implements one pattern from
[patterns.md](patterns.md). The framework discovers it by the presence
of `lab.yml`; nothing else in the repository references individual labs.
Directories starting with `_` are ignored.

```
labs/<id>/
├── lab.yml            # required: metadata, requirements, variables, stages
├── stages/NN-name/    # required: one kustomize directory per stage
├── verify.sh          # required: executable, uses lib/verify.sh
├── README.md          # required: the ask (and persona), diagram, talking points, limits
├── router/*.sh        # optional: configures this lab's part of an FRR fabric router
│                      #   (show|apply|remove|status); see docs/fabric-router.md
└── learn/
    ├── walkthrough.yml  # recommended: guided walkthrough for `labs learn <id>`
    └── quickstart.yaml  # optional: OpenShift console QuickStart, named lab-<id>
```

## Learning aids

Labs teach, so each one should give learners three things between deploying
and destroying:

| Aid | Where | Shown by |
|---|---|---|
| Stage explanations | `explain:` on each stage in `lab.yml` | `labs deploy` after each stage; `--step` pauses between stages |
| Diagrams | Mermaid blocks in `README.md` (topology, and a `sequenceDiagram` when the packet path is the lesson) | GitHub, Obsidian, most Markdown viewers |
| Guided walkthrough | `learn/walkthrough.yml` | `labs learn <id>` |
| Console QuickStart | `learn/quickstart.yaml` (a `ConsoleQuickStart` named `lab-<id>`) | Web console: ? (Help) > Quick Starts. Applied after the last stage, removed by `destroy`, and checked by `plan` like any other object |

`labs topology <id>` needs nothing from the lab: it reads the live namespaces,
networks, Services and pod interfaces (from the `network-status` annotation),
so it works for every lab, VMs included.

A walkthrough has a top-level `title` and `intro`, and `steps` with `title`, `text`, `predict`, `run`, and `notice`. Ask
learners to predict before every surprising result; that's where the learning
happens. `run` must be read-only and may use the `lib/verify.sh` helpers. Prose
fields may use `${LAB_VARIABLES}`.

QuickStart text is console Markdown (```` ```...```{{copy}} ```` adds a copy
button). Because rendering substitutes `${UPPER_SNAKE}` placeholders, the file
must not contain any other dollar signs. Prefer tasks that pair a console
click-path with the equivalent `oc` command, and end each task with a yes/no
review question. The console counts **Yes** as success and **No** as failure,
so phrase every question so the expected answer is Yes ("Do both projects show
no NetworkPolicies?", not "Are there any NetworkPolicies?").

Commands in a QuickStart must work when copied from the console into any shell:
no backslash escapes and no `{{ }}` templates. Keys with dots or slashes, such
as `k8s.v1.cni.cncf.io/network-status`, are the usual trap: escaped jsonpath
works when typed carefully but silently prints nothing when an escape is lost.
Read them with `-o json | jq '.metadata.annotations["<key>"]'` instead, and
offer `oc describe` as a no-jq fallback.

## lab.yml

| Field | Required | Meaning |
|---|---|---|
| `id` | yes | Same as the directory name. Lowercase, digits, dashes. Prefix with a short catalog-style code (e.g. `c02-…`); usually the main catalog ID. |
| `title` | yes | One line, shown in menus. |
| `summary` | yes | Two or three sentences: the ask and what the lab builds. |
| `bucket` | yes | `common`, `advanced`, or `challenge`. |
| `catalog` | yes | Use-case catalog IDs covered, e.g. `[C-02, C-05]`. |
| `topology` | yes | `sno`, `multi-node`, or `hardware`. |
| `fabric` | yes | `none`, `router`, `evpn`, or `srv6`. Anything but `none` needs a BGP router outside the cluster (see [fabric-router.md](fabric-router.md)). |
| `requires.min_ocp` | no | Minimum OpenShift version. |
| `requires.min_nodes` | no | Minimum node count (default 1). |
| `requires.operators` | no | CSV name prefixes that must be installed. |
| `requires.components` | no | Components an admin must install (informational). |
| `requires.bridge_mappings` | no | OVN bridge-mapping (Localnet) names that must exist on a node; may use `${CLUSTER_*}`. Checked by pre-flight. |
| `variables[]` | no | `name`, `default`, `description` for each `${PLACEHOLDER}`; `optional: true` lets a variable with an empty default stay empty. |
| `stages[]` | yes | `path` (kustomize dir), optional `wait` list (`oc wait` arguments), `explain` (what was just built; may use `${VARIABLES}`), and optional `when` (see Stages). |

## Variables

- Placeholders are `${UPPER_SNAKE}`. Every placeholder must be declared in
  `variables:` or be a shared `CLUSTER_*` variable from the profile; anything
  else fails rendering.
- Prefix lab variables with a short lab code (`C21_…`) so profiles can hold
  values for many labs without collisions.
- Defaults must be documentation-safe (see CONTRIBUTING.md).
- A variable with an empty default is required: rendering fails until the
  profile sets it. Add `optional: true` when empty is a meaningful value
  (usually to skip a stage with `when`, or a variable only verify reads).
  Rendering still refuses an empty value inside a manifest, so a variable a
  manifest uses needs a non-empty default instead, such as `none` (a01's
  `A01_ECHO_URL`).
- A placeholder that is the whole value (`vlan: ${C02_VLAN_ID}`) is
  type-inferred, so numbers and booleans render correctly. Placeholders inside
  longer strings stay strings.
- In a string that contains a `${…}` placeholder, plain `$NAME` references are
  substituted too. Embedded shell scripts should take their values from
  environment variables (set with placeholders) instead of mixing both forms.
- Router scripts (`router/*.sh`) may read extra lab-prefixed variables from the
  profile (node addresses, SSH targets). They aren't placeholders, so they're
  documented in the script's header instead of `variables:`.

## Stages

Stages are applied in order with server-side apply, and each stage's `wait`
entries must succeed before the next stage starts. Use stages whenever order
matters, for example "namespace and network before pods" for primary UDNs.
`destroy` removes stages in reverse order, deleting only objects that carry the
lab's own label. A `NodeNetworkConfigurationPolicy` is first re-applied with its
interfaces set to `absent`, so its interfaces are removed from the nodes
(deleting the policy alone would leave them configured). `deploy` first runs `plan`, and refuses if any rendered object
already exists unlabeled or labeled for another lab, so pick object names that
won't collide (prefix namespaces `lab-<code>-`, e.g. `lab-c21-`).

### Optional stages

A stage with `when: "${VAR}"` is used only when that expands to a non-empty
value, so a lab can offer a choice such as "create the node bridge, or use one
that already exists" (c04-linux-bridge-vlan: `when: "${C04_NIC}"`, with
`C04_NIC` declared `optional: true`). A skipped stage is skipped everywhere:
`render`, `plan`, `deploy` (which says so), `status` and `destroy`. So
`destroy` never touches objects the lab didn't render in the current profile;
destroy the lab before changing the variable that decides the stage. Stages
after a skipped one must not depend on it being applied, except through objects
that exist either way (the bridge, in c04).

## Labels (added by the framework)

Every rendered object gets `ocp-network-demos/managed: "true"` and
`ocp-network-demos/lab: <id>`. Labs don't add these themselves. The admission
guardrail relies on them, and `destroy` uses them to clean up.

## Rules

- Lab namespaces must be named `lab-…`. If the namespace is a variable, keep
  the `lab-` prefix in your profile too; the admission guardrail enforces it
  for the lab-runner.
- Never write outside your lab's objects. Shared, cluster-level setup belongs
  in `components/` and is installed by an admin. Lab-owned objects may live in
  `openshift-frr-k8s` and `metallb-system` (FRR-K8s and MetalLB CRs must), and,
  for labs that need cluster-admin, `openperouter-system`. Say so in the lab's
  README.
- Keep YAML plain and readable; learners read it.
