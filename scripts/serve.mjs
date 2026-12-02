// SPDX-License-Identifier: MIT
// Undroid in the browser. Node serves the page; the kernel runs in the tab.
//
//   npm run dev
//   node scripts/serve.mjs [port, default 8788]
//
// The page is web/. Built images are read from run/ when they are there
// (kernel.wasm, base.cpio, system.img, vendor.img, the /data template).
// Guest scripts are docker/, the SDK is the unkernel package, wland is the
// wland package, and Alpine is distros/. COOP/COEP so the kernel can use
// shared memory. Disk images are read with Range and must come back as 206.
import { spawn } from "node:child_process";
import { createReadStream, existsSync, readFileSync, statSync } from "node:fs";
import { createServer } from "node:http";
import { extname, join, normalize, resolve, sep } from "node:path";
import { fileURLToPath } from "node:url";

const repo = resolve(fileURLToPath(new URL("..", import.meta.url)));
const web = join(repo, "web");
const run = join(repo, "run");
const docker = join(repo, "docker");
const distros = join(repo, "distros");
const sdk = join(repo, "node_modules/unkernel/dist");
const wland = join(repo, "node_modules/wland/dist");
const port = Number(process.argv[2] || process.env.UNDROID_PORT || 8788);

const types = {
	".html": "text/html; charset=utf-8",
	".js": "text/javascript; charset=utf-8",
	".mjs": "text/javascript; charset=utf-8",
	".json": "application/json",
	".wasm": "application/wasm",
	".svg": "image/svg+xml",
	".png": "image/png",
	".webmanifest": "application/manifest+json",
	".txt": "text/plain; charset=utf-8",
	".xml": "application/xml",
	".sh": "text/plain; charset=utf-8",
	".gz": "application/gzip",
	".cpio": "application/octet-stream",
	".img": "application/octet-stream",
	".erofs": "application/octet-stream",
};

const isolation = {
	"Cross-Origin-Opener-Policy": "same-origin",
	"Cross-Origin-Embedder-Policy": "require-corp",
	"Cross-Origin-Resource-Policy": "same-origin",
	"X-Content-Type-Options": "nosniff",
};

/** A path inside `root`, or null. */
function inside(root, urlPath) {
	let rel = decodeURIComponent(urlPath.split("?")[0]);
	if (rel.endsWith("/")) rel += "index.html";
	rel = rel.replace(/^\/+/, "");
	const file = normalize(join(root, rel));
	if (file !== root && !file.startsWith(root + sep)) return null;
	return file;
}

const prefixes = [
	["/scripts/", docker],
	["/sdk/", sdk],
	["/wland/", wland],
	["/distros/", distros],
];

function locate(pathname) {
	for (const [prefix, base] of prefixes) {
		if (pathname.startsWith(prefix)) return inside(base, pathname.slice(prefix.length - 1));
	}
	const rel = pathname === "/" ? "/index.html" : pathname;
	const built = inside(run, rel);
	if (built && existsSync(built)) return built;
	return inside(web, rel);
}

/** One `bytes=` range. Unsatisfiable ranges are an error; anything else is ignored. */
function byteRange(header, size) {
	if (!header) return null;
	const m = /^bytes=(\d*)-(\d*)$/.exec(header.trim());
	if (!m || (m[1] === "" && m[2] === "")) return null;
	let start;
	let end;
	if (m[1] === "") {
		const n = Number(m[2]);
		if (!Number.isSafeInteger(n) || n <= 0) return null;
		start = Math.max(0, size - n);
		end = size - 1;
	} else {
		start = Number(m[1]);
		end = m[2] === "" ? size - 1 : Number(m[2]);
	}
	if (!Number.isSafeInteger(start) || !Number.isSafeInteger(end) || start < 0 || start > end || start >= size) {
		return { error: true };
	}
	return { start, end: Math.min(end, size - 1) };
}

function send(req, res, file) {
	let st;
	try {
		st = statSync(file);
	} catch {
		res.writeHead(404, isolation);
		res.end("not found");
		return;
	}
	if (st.isDirectory()) {
		res.writeHead(404, isolation);
		res.end("not found");
		return;
	}
	const ext = extname(file);
	const common = {
		...isolation,
		"accept-ranges": "bytes",
		"content-type": types[ext] || "application/octet-stream",
		"cache-control": "no-cache",
	};
	const range = byteRange(req.headers.range, st.size);
	if (range?.error) {
		res.writeHead(416, { ...common, "content-range": `bytes */${st.size}` });
		res.end();
		return;
	}
	if (req.method === "HEAD") {
		res.writeHead(200, { ...common, "content-length": st.size });
		res.end();
		return;
	}
	if (range) {
		const { start, end } = range;
		res.writeHead(206, {
			...common,
			"content-range": `bytes ${start}-${end}/${st.size}`,
			"content-length": end - start + 1,
		});
		createReadStream(file, { start, end }).pipe(res);
		return;
	}
	res.writeHead(200, { ...common, "content-length": st.size });
	createReadStream(file).pipe(res);
}

function missing() {
	const js = readFileSync(join(web, "android.js"), "utf8");
	const distro = /const DISTRO = "\/distros\/([^"]+)"/.exec(js)?.[1];
	const template = /template: "\.\/([^"]+)"/.exec(js)?.[1];
	const want = [
		["run/kernel.wasm", join(run, "kernel.wasm")],
		["run/base.cpio", join(run, "base.cpio")],
		["run/system.img", join(run, "system.img")],
		["run/vendor.img", join(run, "vendor.img")],
		[template ? `run/${template}` : "run/<data template>", template ? join(run, template) : ""],
		[distro ? `distros/${distro}` : "distros/<alpine>", distro ? join(distros, distro) : ""],
	];
	return want.filter(([, file]) => !file || !existsSync(file)).map(([label]) => label);
}

const server = createServer((req, res) => {
	const url = new URL(req.url || "/", "http://127.0.0.1");
	if (req.method !== "GET" && req.method !== "HEAD") {
		res.writeHead(405, isolation);
		res.end();
		return;
	}
	const file = locate(url.pathname);
	if (!file || !existsSync(file)) {
		res.writeHead(404, isolation);
		res.end("not found");
		return;
	}
	send(req, res, file);
});

server.on("error", (err) => {
	if (err.code === "EADDRINUSE") {
		console.error(`127.0.0.1:${port} is already in use. Stop that server, or run with UNDROID_PORT set to a free port.`);
		process.exit(1);
	}
	throw err;
});

server.listen(port, "127.0.0.1", () => {
	const url = `http://127.0.0.1:${port}/`;
	console.log(url);
	const gone = missing();
	if (gone.length) {
		console.log("The page will load. Boot needs files that are built, not committed:");
		for (const f of gone) console.log(`  missing ${f}`);
		console.log("Alpine: npm run fetch-alpine. The Android images and kernel: docker/README.md, then put them in run/.");
	} else {
		console.log("Images are in place. The guest has no internet from localhost.");
	}
	if (process.env.UNDROID_OPEN !== "0") {
		const opener = process.platform === "darwin" ? "open" : process.platform === "win32" ? "explorer" : "xdg-open";
		spawn(opener, [url], { stdio: "ignore", detached: true }).unref();
	}
});
