#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# Unpack the APEX packages of an Android system image into one ext4 image,
# laid out the way apexd mounts them: /<module name>/... for each APEX
# (from its apex_manifest.pb), plus apex-info-list.xml. The guest mounts it
# at /apex, so Android binaries find bionic, the linker and ART without apexd.
# Runs in the undroid-kernel-build container (debugfs, mke2fs).
#
#   android-apex.py system.img apex.img
import os
import shutil
import subprocess
import sys
import tempfile
import zipfile

system_img, out_img = sys.argv[1], sys.argv[2]
work = tempfile.mkdtemp(prefix="apex-", dir=os.path.dirname(os.path.abspath(out_img)))
root = os.path.join(work, "root")
os.makedirs(root)


def debugfs(img, cmd):
    subprocess.run(["debugfs", "-R", cmd, img], check=True, capture_output=True)


def manifest_name(pb):
    # apex_manifest.pb: field 1 (name, string) and field 2 (version, varint).
    i, name, version = 0, None, 0
    while i < len(pb):
        key = pb[i]; i += 1
        field, wt = key >> 3, key & 7
        if wt == 2:
            n = shift = 0
            while True:
                b = pb[i]; i += 1
                n |= (b & 0x7F) << shift; shift += 7
                if not b & 0x80:
                    break
            if field == 1:
                name = pb[i:i + n].decode()
            i += n
        elif wt == 0:
            v = shift = 0
            while True:
                b = pb[i]; i += 1
                v |= (b & 0x7F) << shift; shift += 7
                if not b & 0x80:
                    break
            if field == 2:
                version = v
        else:
            break
    return name, version


apex_dir = os.path.join(work, "pkgs")
os.makedirs(apex_dir)
debugfs(system_img, f"rdump /system/apex {apex_dir}")
infos = []
for fn in sorted(os.listdir(os.path.join(apex_dir, "apex"))):
    path = os.path.join(apex_dir, "apex", fn)
    if fn.endswith(".capex"):
        with zipfile.ZipFile(path) as z:
            inner = os.path.join(work, fn[:-6] + ".apex")
            with z.open("original_apex") as src, open(inner, "wb") as dst:
                shutil.copyfileobj(src, dst)
        os.remove(path)
        path = inner
    with zipfile.ZipFile(path) as z:
        name, version = manifest_name(z.read("apex_manifest.pb"))
        payload = os.path.join(work, "payload.img")
        with z.open("apex_payload.img") as src, open(payload, "wb") as dst:
            shutil.copyfileobj(src, dst)
    kind = subprocess.run(["file", "-b", payload], capture_output=True, text=True).stdout
    dest = os.path.join(root, name)
    if "ext" in kind:
        tmp = os.path.join(work, "x")
        os.makedirs(tmp)
        debugfs(payload, f"rdump / {tmp}")
        os.rename(os.path.join(tmp, ""), dest) if False else shutil.move(tmp, dest)
        shutil.rmtree(os.path.join(dest, "lost+found"), ignore_errors=True)
    elif "EROFS" in kind or "erofs" in kind:
        subprocess.run(["fsck.erofs", f"--extract={dest}", payload], check=True)
    else:
        sys.exit(f"{fn}: unknown payload type: {kind}")
    os.remove(payload)
    os.remove(path)
    infos.append((name, version, fn))
    print(f"{name:45} v{version:<12} {fn}")

with open(os.path.join(root, "apex-info-list.xml"), "w") as f:
    f.write('<?xml version="1.0" encoding="utf-8"?>\n<apex-info-list>\n')
    for name, version, fn in infos:
        f.write(f'    <apex-info moduleName="{name}" modulePath="/system/apex/{fn}" '
                f'preinstalledModulePath="/system/apex/{fn}" versionCode="{version}" '
                f'versionName="" isFactory="true" isActive="true" provideSharedApexLibs="false"/>\n')
    f.write("</apex-info-list>\n")

size_mb = int(subprocess.run(["du", "-sm", root], capture_output=True, text=True).stdout.split()[0])
if os.path.exists(out_img):
    os.remove(out_img)
subprocess.run(["mke2fs", "-q", "-t", "ext4", "-L", "apex", "-d", root, out_img,
                f"{size_mb * 11 // 10 + 32}M"], check=True)
shutil.rmtree(work)
print(f"{out_img}: {len(infos)} APEXes, {size_mb} MiB of files")
