# ocp-network-demos - thin wrapper around bin/labs (everything also works without just).
# Select an environment profile with:  OND_ENV=<name> just <recipe> ...

set shell := ["bash", "-euo", "pipefail", "-c"]

labs := quote(justfile_directory() / "bin/labs")

# Show available recipes
default:
    @just --list --unsorted

# Interactive menu
menu:
    @{{labs}} menu

# List all labs
list:
    @{{labs}} list

# Describe a lab: purpose, variables, and what it will create
info lab:
    @{{labs}} info {{lab}}

# Print rendered manifests (applies nothing)
render lab:
    @{{labs}} render {{lab}}

# Write rendered manifests to out/<env>/<lab>/ for GitOps
export lab:
    @{{labs}} export {{lab}}

# Show what deploy would create or update, and any CONFLICTs
plan lab:
    @{{labs}} plan {{lab}}

# Pre-flight and plan, then deploy a lab stage by stage
deploy lab:
    @{{labs}} deploy {{lab}}

# Deploy one stage at a time, with an explanation after each
step lab:
    @{{labs}} deploy {{lab}} --step

# Guided walkthrough of a deployed lab
learn lab:
    @{{labs}} learn {{lab}}

# Live view of a lab's networks, pods and interfaces
topology lab:
    @{{labs}} topology {{lab}}

# Run a lab's verification tests
verify lab:
    @{{labs}} verify {{lab}}

# Show a lab's objects on the cluster
status lab:
    @{{labs}} status {{lab}}

# Networking objects on the cluster and who owns them (read-only)
inventory:
    @{{labs}} inventory

# Remove a lab (only objects it created)
destroy lab:
    @{{labs}} destroy {{lab}}

# Deploy, verify, and destroy a lab (smoke test)
cycle lab:
    @{{labs}} deploy {{lab}} && {{labs}} verify {{lab}}; rc=$?; {{labs}} destroy {{lab}}; exit $rc

# Scaffold a new lab from labs/_template
new lab:
    @{{labs}} new {{lab}}

# Check local tools and cluster access
doctor:
    @{{labs}} doctor

# ADMIN: install lab-system RBAC and guardrails, plus optional components
bootstrap *components:
    @{{labs}} bootstrap {{components}}

# ADMIN: mint a scoped lab-runner token to a local file outside the repo
token duration="8h":
    @{{labs}} token {{duration}}

# One-time repo setup: enable the public-safety pre-commit hook
setup:
    git config core.hooksPath .githooks
    @echo "pre-commit hook enabled. Add lab-specific identifiers to .git/info/public-safety-denylist (never committed)."

# Scan every file for secrets and environment-specific details
check:
    python3 -I hack/public_safety_check.py --all
    python3 -I hack/patterns_check.py
    @command -v gitleaks >/dev/null && gitleaks dir . --config .gitleaks.toml --redact --no-banner || echo "gitleaks not installed; skipped"

# Check that docs/patterns.md lists every lab with the right status
patterns:
    python3 -I hack/patterns_check.py

# Build the lab-runner image
image tag="localhost/ocp-network-demos:dev":
    podman build -t {{tag}} -f Containerfile .
