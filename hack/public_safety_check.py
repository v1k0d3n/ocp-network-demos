#!/usr/bin/env python3
"""Public-repo safety check.

Rejects secrets and environment-specific details (real IP addresses, private
DNS names, locally denylisted identifiers) before they reach Git. Also flags
wording rules for public material: name personas (administrator, developer,
user) rather than the sales relationship, and describe other virtualization
platforms generically instead of naming vendor products.

Usage:
  hack/public_safety_check.py --staged      # pre-commit hook: staged content
  hack/public_safety_check.py --all         # every tracked + untracked (non-ignored) file
  hack/public_safety_check.py FILE [...]    # specific files

Local denylist (never committed): .git/info/public-safety-denylist and/or the
file named by $OND_DENYLIST. One case-insensitive substring per line; lines
starting with '#' are ignored. Put your lab's hostnames, domains, and other
identifiers there.

False positive on a line that is genuinely safe? Append the marker
"public-safety:allow" to that line, and explain why in review.
"""
import ipaddress
import os
import re
import subprocess
import sys

ROOT = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True).stdout.strip() or "."
ALLOW_MARKER = "public-safety:" + "allow"

# Patterns are assembled from fragments so this file does not flag itself.
B = "-----" + "BEGIN"
SECRET_PATTERNS = [
    ("private key block", re.compile(B + r" [A-Z ]*PRIVATE KEY")),
    ("OpenShift API token", re.compile(r"sha256" + r"~[A-Za-z0-9_-]{20,}")),
    ("JSON Web Token", re.compile(r"ey" + r"J[A-Za-z0-9_-]{10,}\.ey" + r"J[A-Za-z0-9_-]{10,}")),
    ("kubeconfig credential", re.compile(r"client-(key|certificate)" + r"-data\s*:")),
    ("pull secret", re.compile(r"\"au" + r"ths\"\s*:\s*\{")),
    ("GitHub token", re.compile(r"\bgh[pousr]" + r"_[A-Za-z0-9]{30,}")),
    ("AWS access key", re.compile(r"\bAK" + r"IA[0-9A-Z]{16}\b")),
    ("password literal", re.compile(r"(?i)\b(pass(word)?|passwd|secret|api[_-]?key)\s*[:=]\s*['\"]?(?![<${]|\s|$|['\"]?\s*$|changeme|example|REDACTED)[^\s'\"#]{6,}")),
]
# Wording rules (see CONTRIBUTING.md, "Wording"). Fragments again keep this file clean.
WORDING_TERMS = [
    "cust" + "omers?",
    "vm" + "ware", "vsph" + "ere", "vcen" + "ter", "es" + "xi", "vmot" + "ion", "vmker" + "nel",
    "ns" + "x", "vd" + "s", "vr" + "ni", "broad" + "com",
]
WORDING = re.compile(r"(?i)\b(" + "|".join(WORDING_TERMS) + r")\b")
PRIVATE_TLD = re.compile(r"\b(?:[a-z0-9-]+\.)+(?:local|lan|home|internal|corp|lab|localdomain|intranet|home\.arpa)\b", re.I)
IPV4 = re.compile(r"(?<![\w.])(\d{1,3}(?:\.\d{1,3}){3})(?:/(\d{1,2}))?(?![\w.])")
IPV6 = re.compile(r"(?<![\w:])([0-9a-fA-F]{0,4}(?::[0-9a-fA-F]{0,4}){2,7})(?:/(\d{1,3}))?(?![\w:])")


def load_allow():
    nets, domains = [], []
    path = os.path.join(ROOT, ".public-safety-allow")
    if os.path.exists(path):
        for line in open(path, encoding="utf8"):
            line = line.split("#", 1)[0].strip()
            if not line:
                continue
            kind, _, value = line.partition(" ")
            if kind == "cidr":
                nets.append(ipaddress.ip_network(value.strip(), strict=False))
            elif kind == "domain":
                domains.append(value.strip().lower())
    return nets, domains


def load_denylist():
    entries = []
    for path in [os.path.join(ROOT, ".git", "info", "public-safety-denylist"), os.environ.get("OND_DENYLIST", "")]:
        if path and os.path.exists(path):
            for line in open(path, encoding="utf8"):
                line = line.strip()
                if line and not line.startswith("#"):
                    entries.append(line.lower())
    return entries


def git_lines(args):
    out = subprocess.run(["git"] + args, cwd=ROOT, capture_output=True, text=True, check=True).stdout
    return [l for l in out.splitlines() if l]


def read(path, staged):
    if staged:
        res = subprocess.run(["git", "show", f":{path}"], cwd=ROOT, capture_output=True)
        data = res.stdout
    else:
        try:
            with open(os.path.join(ROOT, path), "rb") as fh:
                data = fh.read()
        except (IsADirectoryError, FileNotFoundError):
            return None
    if b"\0" in data[:8192]:
        return None  # binary
    return data.decode("utf8", errors="replace")


def addr_allowed(text, nets):
    try:
        net = ipaddress.ip_network(text, strict=False)
    except ValueError:
        return True  # not an address (version string, time, MAC, ...)
    return any(net.version == n.version and net.subnet_of(n) for n in nets)


def scan(path, content, nets, domains, deny):
    findings = []
    if os.path.basename(path) == ".public-safety-allow":
        return findings
    for no, line in enumerate(content.splitlines(), 1):
        if ALLOW_MARKER in line:
            continue
        low = line.lower()
        for name, pat in SECRET_PATTERNS:
            if pat.search(line):
                findings.append((no, f"possible secret ({name})"))
        for m in IPV4.finditer(line):
            octets = m.group(1).split(".")
            if any(int(o) > 255 for o in octets):
                continue
            cidr = m.group(1) + (f"/{m.group(2)}" if m.group(2) else "")
            if not addr_allowed(cidr, nets):
                findings.append((no, f"non-documentation IPv4 address '{cidr}' (use 192.0.2.0/24, 198.51.100.0/24 or 203.0.113.0/24)"))
        for m in IPV6.finditer(line):
            token = m.group(1)
            if "::" not in token and token.count(":") < 7:
                continue
            cidr = token + (f"/{m.group(2)}" if m.group(2) else "")
            if not addr_allowed(cidr, nets):
                findings.append((no, f"non-documentation IPv6 address '{cidr}' (use 2001:db8::/32)"))
        for m in PRIVATE_TLD.finditer(line):
            d = m.group(0).lower()
            if not any(d == a or d.endswith("." + a) for a in domains):
                findings.append((no, f"private DNS name '{m.group(0)}' (use example.com)"))
        for m in WORDING.finditer(line):
            findings.append((no, f"wording: '{m.group(0)}' (use persona terms such as administrator/developer/user, and generic hypervisor terms; see CONTRIBUTING.md)"))
        for entry in deny:
            if entry in low:
                findings.append((no, "matches local denylist entry (lab-specific identifier)"))
    return findings


def main(argv):
    staged = "--staged" in argv
    if staged:
        files = git_lines(["diff", "--cached", "--name-only", "--diff-filter=ACMR"])
    elif "--all" in argv:
        files = git_lines(["ls-files", "-co", "--exclude-standard"])
    else:
        files = [a for a in argv if not a.startswith("--")]
    nets, domains = load_allow()
    deny = load_denylist()
    bad = 0
    for path in files:
        content = read(path, staged)
        if content is None:
            continue
        for no, msg in scan(path, content, nets, domains, deny):
            print(f"{path}:{no}: {msg}")
            bad += 1
    if bad:
        print(f"\npublic-safety: {bad} finding(s). This repo is treated as public; fix or justify each one.", file=sys.stderr)
        return 1
    print(f"public-safety: OK ({len(files)} file(s) checked, {len(deny)} local denylist entr{'y' if len(deny) == 1 else 'ies'})")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
