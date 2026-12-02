#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# Which libraries a set of files from one Android vendor image needs, and
# where each is found: the target vendor image, the source vendor image
# (then it must be copied too), or the system side (LL-NDK in /system/lib64,
# VNDK in the system_ext VNDK APEX). Runs in the undroid-kernel-build
# container (debugfs, readelf).
#   android-deps.py SYSTEM.img TARGET_VENDOR.img SOURCE_VENDOR.img PATH...
import os
import subprocess
import sys
import tempfile

system, target, source, paths = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
tmp = tempfile.mkdtemp()


def ls(img, d):
    out = subprocess.run(["debugfs", "-R", f"ls -p {d}", img], capture_output=True, text=True).stdout
    return {f.split("/")[5] for f in out.splitlines() if f.count("/") >= 6 and f.split("/")[5] not in (".", "..")}


def needed(img, path):
    local = os.path.join(tmp, path.replace("/", "_"))
    subprocess.run(["debugfs", "-R", f"dump {path} {local}", img], capture_output=True)
    out = subprocess.run(["readelf", "-d", local], capture_output=True, text=True).stdout
    return [l.split("[")[1].split("]")[0] for l in out.splitlines() if "(NEEDED)" in l]


vndk = "/system_ext/apex/com.android.vndk.current/lib64"
system_libs = ls(system, "/system/lib64") | ls(system, vndk) | ls(system, "/system/lib64/bootstrap")
target_libs = ls(target, "/lib64")
source_libs = ls(source, "/lib64")

todo, seen, copy = list(paths), set(), []
while todo:
    p = todo.pop()
    if p in seen:
        continue
    seen.add(p)
    for lib in needed(source, p):
        if lib in system_libs:
            where = "system"
        elif lib in source_libs and lib not in target_libs:
            where = "copy"
            if f"/lib64/{lib}" not in seen:
                copy.append(f"/lib64/{lib}")
                todo.append(f"/lib64/{lib}")
        elif lib in target_libs:
            where = "target" + (" (also in source: keep target's?)" if lib in source_libs else "")
        else:
            where = "MISSING"
        print(f"{p:70} -> {lib:40} {where}")
print("\ncopy:", " ".join(sorted(set(copy))))
