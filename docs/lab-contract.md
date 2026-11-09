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

Walkthrough steps have `title`, `text`, `predict`, `run`, and `notice`. Ask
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
| `id` | yes | Same as the directory name. Lowercase, digits, dashes. Prefix with the catalog ID (e.g. `c02-…`). |
| `title` | yes | One line, shown in menus. |
| `summary` | yes | Two or three sentences: the ask and what the lab builds. |
| `bucket` | yes | `common`, `advanced`, or `challenge`. |
| `catalog` | yes | Use-case catalog IDs covered, e.g. `[C-02, C-05]`. |
| `topology` | yes | `sno`, `multi-node`, or `hardware`. |
| `fabric` | yes | `none`, `router`, or `evpn` (needs `components/fabric-router`). |
| `requires.min_ocp` | no | Minimum OpenShift version. |
| `requires.min_nodes` | no | Minimum node count (default 1). |
| `requires.operators` | no | CSV name prefixes that must be installed. |
| `requires.components` | no | Components an admin must install (informational). |
| `variables[]` | no | `name`, `default`, `description` for each `${PLACEHOLDER}`. |
| `stages[]` | yes | `path` (kustomize dir), optional `wait` list (`oc wait` arguments), and `explain` (what was just built; may use `${VARIABLES}`). |

## Variables

- Placeholders are `${UPPER_SNAKE}`. Every placeholder must be declared in
  `variables:` or be a shared `CLUSTER_*` variable from the profile; anything
  else fails rendering.
- Prefix lab variables with a short lab code (`C21_…`) so profiles can hold
  values for many labs without collisions.
- Defaults must be documentation-safe (see CONTRIBUTING.md).
- A placeholder that is the whole value (`vlan: ${C02_VLAN_ID}`) is
  type-inferred, so numbers and booleans render correctly. Placeholders inside
  longer strings stay strings.

## Stages

Stages are applied in order with server-side apply, and each stage's `wait`
entries must succeed before the next stage starts. Use stages whenever order
matters, for example "namespace and network before pods" for primary UDNs.
`destroy` removes stages in reverse order, deleting only objects that carry the
lab's own label. `deploy` first runs `plan`, and refuses if any rendered object
already exists unlabeled or labeled for another lab, so pick object names that
won't collide (prefix namespaces `lab-<id>-`).

## Labels (added by the framework)

Every rendered object gets `ocp-network-demos/managed: "true"` and
`ocp-network-demos/lab: <id>`. Labs don't add these themselves. The admission
guardrail relies on them, and `destroy` uses them to clean up.

## Rules

- Lab namespaces must be named `lab-…`.
- Never write outside your lab's objects. Shared, cluster-level setup belongs
  in `components/` and is installed by an admin.
- Keep YAML plain and readable; learners read it.
