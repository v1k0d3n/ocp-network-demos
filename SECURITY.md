# Security

- This repository must never contain credentials or environment-specific data.
  See [CONTRIBUTING.md](CONTRIBUTING.md#public-repo-rules-non-negotiable).
- If you find a secret or lab-specific detail in the repository or its history,
  do not open a public issue. Contact the maintainers privately so the value can
  be rotated and the history cleaned.
- The `lab-runner` ServiceAccount is intentionally limited (see
  [docs/architecture.md](docs/architecture.md)). Report any way to make it act
  outside lab-owned objects as a security issue.
- Labs are for lab and demo clusters. Several of them change node networking or
  cluster-wide routing; do not run them on production clusters.
