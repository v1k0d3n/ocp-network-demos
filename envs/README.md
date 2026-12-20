# Environment profiles

A profile holds every value that is specific to **your** cluster and network:
NIC and bridge names, VLAN IDs, BGP ASNs, router addresses, and any lab
variable you want to override.

- `example.env` is the only tracked profile. It uses **documentation values
  only** (RFC 5737 / RFC 3849 addresses, RFC 5398 ASNs, `example.com`).
- Create your own with `cp envs/example.env envs/local.env` and edit it.
  Everything in `envs/` except this README and `example.env` is git-ignored.
- Start a lab's section with `bin/labs env <id> >> envs/local.env`: it appends
  the lab's variables: required ones and any your profile already sets are
  active (with that value and the default beside it), the rest are commented
  out with their defaults, plus any router-script and verify-only variables. `bin/labs info <id>` shows the values in effect.
- Select a profile with `OND_ENV=<name>` (looks for `envs/<name>.env`) or
  `OND_ENV=/path/to/file.env`. The default is `envs/local.env` when it exists,
  otherwise `envs/example.env`.

Variable naming:

- `CLUSTER_*` are shared by many labs (for example the cluster and router BGP
  ASNs, and the Localnet bridge-mapping name).
- `<LABPREFIX>_*` (for example `C21_*`) belong to one lab and are declared, with
  defaults and descriptions, in that lab's `lab.yml`. Variables used only by a
  lab's router script (node addresses, `*_ROUTER_SSH`) or by its verify
  (`*_CLIENT_SSH`) are documented in that script's header.
- `FABRIC_ROUTER_*` are used by `router/base.sh`, which prepares an FRR host as
  the fabric router (see [docs/fabric-router.md](../docs/fabric-router.md)).
- Variables with no default must be set, unless the lab marks them
  `optional: true`; `example.env` gives each required one a documentation
  value, so every lab renders with it.

> Never put credentials in a profile. Cluster access comes from your kubeconfig
> or from a scoped token file (`OND_API` + `OND_TOKEN_FILE`) kept outside the repo.
