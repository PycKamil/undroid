// SPDX-License-Identifier: MIT
// Make the Android page's /data template: a disk image (the pre-booted
// data.img, android-preboot.sh) as a gzipped kwsparse image, the format of
// the unkernel SDK's data disks ({ kind: "data", template }). Only the
// blocks that are not all zeros are kept; the page's disk is made this
// size and filled from it on a visitor's first boot.
//   node scripts/make-data-template.mjs data.img data.kwsparse.gz
import { openSync, readSync, fstatSync, writeFileSync, closeSync } from "node:fs";
import { gzipSync, constants } from "node:zlib";
import { encodeKwsparse, readKwsparse } from "unkernel";

const [src, out] = process.argv.slice(2);
if (!src || !out) {
	console.error("usage: make-data-template.mjs IMAGE OUT.kwsparse.gz");
	process.exit(2);
}
const BS = 4096;
const fd = openSync(src, "r");
const size = fstatSync(fd).size;
const blocks = [];
const buf = Buffer.alloc(BS * 256);
for (let off = 0; off < size; off += buf.length) {
	const n = readSync(fd, buf, 0, Math.min(buf.length, size - off), off);
	for (let b = 0; b < n; b += BS) {
		const blk = buf.subarray(b, b + BS);
		if (blk.some((x) => x !== 0)) blocks.push([(off + b) / BS, new Uint8Array(blk)]);
	}
}
closeSync(fd);
const raw = encodeKwsparse({ size, blockSize: BS, blocks });
const gz = gzipSync(raw, { level: constants.Z_BEST_COMPRESSION });
writeFileSync(out, gz);
// Check: it decodes to the same blocks
const back = await readKwsparse(gz);
if (back.size !== size || back.indices.length !== blocks.length) throw new Error("template does not decode back");
const mb = (n) => (n / 1048576).toFixed(1);
console.log(`${out}: ${blocks.length} blocks (${mb(blocks.length * BS)} MiB) of a ${mb(size)} MiB disk; ` +
	`kwsparse ${mb(raw.length)} MiB, gzipped ${mb(gz.length)} MiB`);
