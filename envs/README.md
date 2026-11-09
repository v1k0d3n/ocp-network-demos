# Environment profiles

A profile holds every value that is specific to **your** cluster and network:
NIC and bridge names, VLAN IDs, BGP ASNs, router addresses, and any lab
variable you want to override.

- `example.env` is the only tracked profile. It uses **documentation values
  only** (RFC 5737 / RFC 3849 addresses, RFC 5398 ASNs, `example.com`).
- Create your own with `cp envs/example.env envs/local.env` and edit it.
  Everything in `envs/` except this README and `example.env` is git-ignored.
- Select a profile with `OND_ENV=<name>` (looks for `envs/<name>.env`) or
  `OND_ENV=/path/to/file.env`. The default is `envs/local.env` when it exists,
  otherwise `envs/example.env`.

Variable naming:

- `CLUSTER_*` are shared by many labs (for example the uplink bridge).
- `<LABPREFIX>_*` (for example `C21_*`) belong to one lab and are declared, with
  defaults and descriptions, in that lab's `lab.yml`.

> Never put credentials in a profile. Cluster access comes from your kubeconfig
> or from a scoped token file (`OND_API` + `OND_TOKEN_FILE`) kept outside the repo.
