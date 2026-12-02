#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# Write a minimal DEX file (version 035) with one class:
#   public class Hello { public static void main(String[] a) { System.out.println(MSG); } }
# so ART can be tested without a JDK or the Android build tools.
#   make-hello-dex.py out.dex ["message"]
import hashlib
import struct
import sys
import zlib

out = sys.argv[1]
msg = sys.argv[2] if len(sys.argv) > 2 else "Hello from ART on unkernel"
assert msg[0] < "L", "the message must sort first among the strings"

# string_ids must be sorted (by UTF-16 code units; all ASCII here).
strings = [msg, "LHello;", "Ljava/io/PrintStream;", "Ljava/lang/Object;", "Ljava/lang/String;",
           "Ljava/lang/System;", "V", "VL", "[Ljava/lang/String;", "main", "out", "println"]
assert strings == sorted(strings)
S = {s: i for i, s in enumerate(strings)}
types = ["LHello;", "Ljava/io/PrintStream;", "Ljava/lang/Object;", "Ljava/lang/String;",
         "Ljava/lang/System;", "V", "[Ljava/lang/String;"]
T = {t: i for i, t in enumerate(types)}
# protos sorted by (return type, parameters): (String) before (String[])
protos = [("VL", "V", ["Ljava/lang/String;"]), ("VL", "V", ["[Ljava/lang/String;"])]
fields = [("Ljava/lang/System;", "out", "Ljava/io/PrintStream;")]
methods = [("LHello;", 1, "main"), ("Ljava/io/PrintStream;", 0, "println")]  # (class, proto, name)


def uleb(n):
    b = bytearray()
    while True:
        x = n & 0x7F
        n >>= 7
        b.append(x | (0x80 if n else 0))
        if not n:
            return bytes(b)


def align(buf, n=4):
    buf += b"\0" * (-len(buf) % n)


HDR = 0x70
off_strings = HDR
off_types = off_strings + 4 * len(strings)
off_protos = off_types + 4 * len(types)
off_fields = off_protos + 12 * len(protos)
off_methods = off_fields + 8 * len(fields)
off_classes = off_methods + 8 * len(methods)
off_data = off_classes + 32

data = bytearray()
pos = lambda: off_data + len(data)

# code_item of main: sget-object v0, System.out; const-string v1, msg;
# invoke-virtual {v0, v1}, println; return-void. Registers v0, v1 and the
# argument in v2.
align(data)
off_code = pos()
insns = [0x0062, 0, 0x011A, S[msg], 0x206E, 1, 0x0010, 0x000E]
data += struct.pack("<HHHHII", 3, 1, 2, 0, 0, len(insns)) + struct.pack(f"<{len(insns)}H", *insns)

off_typelists = []
for _, _, params in protos:
    align(data)
    off_typelists.append(pos())
    data += struct.pack("<I", len(params)) + b"".join(struct.pack("<H", T[p]) for p in params)
align(data)

off_strdata = []
for s in strings:
    off_strdata.append(pos())
    data += uleb(len(s)) + s.encode() + b"\0"

off_classdata = pos()
data += uleb(0) + uleb(0) + uleb(1) + uleb(0)        # 1 direct method
data += uleb(0) + uleb(0x9) + uleb(off_code)        # method 0, public static

align(data)
off_map = pos()
items = [(0x0000, 1, 0), (0x0001, len(strings), off_strings), (0x0002, len(types), off_types),
         (0x0003, len(protos), off_protos), (0x0004, len(fields), off_fields),
         (0x0005, len(methods), off_methods), (0x0006, 1, off_classes),
         (0x2001, 1, off_code), (0x1001, len(protos), off_typelists[0]),
         (0x2002, len(strings), off_strdata[0]), (0x2000, 1, off_classdata), (0x1000, 1, off_map)]
data += struct.pack("<I", len(items)) + b"".join(struct.pack("<HHII", t, 0, n, o) for t, n, o in items)

body = bytearray()
body += b"".join(struct.pack("<I", o) for o in off_strdata)
body += b"".join(struct.pack("<I", S[t]) for t in types)
body += b"".join(struct.pack("<III", S[sh], T[r], off_typelists[i]) for i, (sh, r, _) in enumerate(protos))
body += b"".join(struct.pack("<HHI", T[c], T[t], S[n]) for c, n, t in fields)
body += b"".join(struct.pack("<HHI", T[c], p, S[n]) for c, p, n in methods)
body += struct.pack("<IIIIIIII", T["LHello;"], 0x1, T["Ljava/lang/Object;"], 0, 0xFFFFFFFF, 0, off_classdata, 0)
assert HDR + len(body) == off_data

size = off_data + len(data)
header = bytearray(b"dex\n035\0" + b"\0" * 24)
header += struct.pack("<IIIIII", size, HDR, 0x12345678, 0, 0, off_map)
for n, o in [(len(strings), off_strings), (len(types), off_types), (len(protos), off_protos),
             (len(fields), off_fields), (len(methods), off_methods), (1, off_classes)]:
    header += struct.pack("<II", n, o)
header += struct.pack("<II", len(data), off_data)
assert len(header) == HDR
dex = header + body + data
dex[12:32] = hashlib.sha1(dex[32:]).digest()
dex[8:12] = struct.pack("<I", zlib.adler32(dex[12:]))
open(out, "wb").write(dex)
print(f"{out}: {len(dex)} bytes")
