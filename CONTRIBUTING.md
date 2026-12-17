# Contributing

## Public-repo rules (non-negotiable)

Treat this repository as **public**, even while it is private.

1. **No secrets of any kind.** No tokens, kubeconfigs, pull secrets, passwords,
   private keys, or certificates. Cluster access always comes from outside the
   repo (your kubeconfig, or a token file under `~/.config/`).
2. **No details from any real lab or production environment.** That includes IP
   addresses and subnets, hostnames, domain names, cluster names, VLAN IDs and
   BGP ASNs from a real network, NIC names from specific hardware, usernames,
   and screenshots or logs taken from a real cluster.
3. **Use documentation values in everything committed:**

   | Kind | Use |
   |---|---|
   | IPv4 | `192.0.2.0/24`, `198.51.100.0/24`, `203.0.113.0/24` (RFC 5737) |
   | IPv6 | `2001:db8::/32` (RFC 3849) |
   | BGP ASN | `64496`-`64511` (RFC 5398) |
   | Domains | `example.com`, `example.net`, `example.org` (RFC 2606) |
   | Hostnames | `node-0.example.com`, `router.example.com` |

   Well-known OpenShift defaults (for example the `10.128.0.0/14` cluster
   network) are allowed; see `.public-safety-allow`.
4. **Wording: personas, not relationships; generic platforms, not vendors.**
   This material may be presented publicly. Write for the people using the
   platform (administrators, developers, users) rather than describing them by
   their commercial relationship. When comparing with another virtualization
   platform, use generic terms: "on-premises hypervisor", "virtual switch",
   "distributed virtual switch", "VLAN-backed VM network", "SDN overlay",
   "distributed firewall", "live migration". Don't name competing products.
   The public-safety check flags the common offenders.
5. **Your real values go in `envs/local.env`** (or any other file in `envs/`),
   which is git-ignored. Rendered output goes to `out/`, also git-ignored.

### Guardrails

- `just setup` enables the pre-commit hook (`.githooks/pre-commit`), which runs
  `hack/public_safety_check.py` and, if installed, `gitleaks` on staged changes.
- Add your own lab's identifiers (hostnames, domains, cluster names) to
  `.git/info/public-safety-denylist`. That file stays on your machine and is
  never committed; the hook blocks any commit containing those strings.
- CI runs the public-safety check and gitleaks (full history) on every pull
  request and on pushes to main. `just patterns` is not part of CI; run it
  locally.
- `just check` scans the whole working tree.

If the scanner flags something that is genuinely safe, add the marker
`public-safety:allow` to that line and explain why in the pull request.

## Adding a lab

Start from [docs/patterns.md](docs/patterns.md): pick a planned pattern, or add
yours there first, so the variables and scope are agreed before the YAML.

```bash
bin/labs new c03-localnet-dedicated-uplink     # copies labs/_template
```

Then edit only files inside `labs/c03-localnet-dedicated-uplink/`:

- `lab.yml`: metadata, requirements, variables (with safe defaults), stages
- `stages/NN-*/`: plain Kustomize, applied in order
- `verify.sh`: assertions using `lib/verify.sh`
- `README.md`: the ask (and who asks it), what it builds, talking points, limitations
- `learn/walkthrough.yml` (recommended): the guided predict / run / notice walkthrough
- `router/*.sh` (only if the lab needs a fabric router): configures this lab's
  part of an FRR host, with `show|apply|remove|status`; see
  [docs/fabric-router.md](docs/fabric-router.md)

The lab appears in `labs list` and the menu automatically. See
[docs/lab-contract.md](docs/lab-contract.md) for the full contract.

Before opening a pull request, run on a real cluster:

```bash
just cycle <lab>     # deploy, verify, destroy
just check
just patterns   # lab is listed in docs/patterns.md with the right status
```
