#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# The /proc/config.gz Android's VINTF check reads (android-init.sh writes it,
# kernel option PROC_CONFIG_GZ_WRITABLE): this kernel's own .config, with
# every option a compatibility matrix requires for a kernel version set as
# required (unconditional requirements, and conditional ones whose
# conditions then hold). Each changed line is listed on stderr.
#   android-kconfig.py MATRIX.xml VERSION KERNEL.config OUT.gz
import gzip
import sys
import xml.etree.ElementTree as ET

matrix, version, cfgpath, out = sys.argv[1:5]
order, cfg = [], {}
for line in open(cfgpath):
    line = line.rstrip("\n")
    if line.startswith("CONFIG_") and "=" in line:
        k, v = line.split("=", 1)
    elif line.startswith("# CONFIG_") and line.endswith(" is not set"):
        k, v = line[2:-11], "n"
    else:
        continue
    if k not in cfg:
        order.append(k)
    cfg[k] = v


def value(v):
    return v.strip('"')


def holds(k, v):
    got = cfg.get(k, "n")
    if v in ("y", "m"):
        return got in ("y", "m")
    if v == "n":
        return got == "n"
    return value(got) == value(v)


blocks = [k for k in ET.parse(matrix).getroot().findall("kernel") if k.get("version") == version]
if not blocks:
    sys.exit(f"no kernel {version} in {matrix}")
changed = []
for _ in range(3):  # conditions may come to hold once others are set
    for k in blocks:
        cond = k.find("conditions")
        if cond is not None and not all(holds(c.findtext("key"), c.findtext("value")) for c in cond.findall("config")):
            continue
        for c in k.findall("config"):
            key, val = c.findtext("key"), c.findtext("value")
            if not holds(key, val):
                changed.append(f"{key}: {cfg.get(key, 'n')} -> {val}")
                if key not in cfg:
                    order.append(key)
                cfg[key] = val if val in ("y", "m", "n") or val.lstrip("-").isdigit() or val.startswith("0x") else f'"{value(val)}"'
lines = [f"# {k} is not set" if cfg[k] == "n" else f"{k}={cfg[k]}" for k in order]
with gzip.open(out, "wt") as f:
    f.write("\n".join(lines) + "\n")
print(f"{out}: {len(lines)} options, {len(changed)} set for Android's matrix ({version}):", file=sys.stderr)
print("\n".join(f"  {c}" for c in changed), file=sys.stderr)
