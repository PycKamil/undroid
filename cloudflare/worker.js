// SPDX-License-Identifier: MIT
// The undroid Worker: the site's static files (the `assets` binding serves
// them before this code runs except `/` and `/index.html`), and a Wisp relay
// at /wisp/ that gives the Android in the page its internet: the guest's TCP
// connections, multiplexed over one WebSocket (Wisp v1,
// https://github.com/MercuryWorkshop/wisp-protocol), opened from Cloudflare's
// network with connect().
//
// Packet: type u8 | stream id u32 LE | payload.
//   CONNECT(1): stream type u8 (1 = TCP) | port u16 LE | host (UTF-8)
//   DATA(2): bytes; CONTINUE(3): buffer remaining u32 LE; CLOSE(4): reason u8
// The SDK resolves names to stand-in addresses and sends the name here, so
// DNS needs nothing more. UDP (stream type 2) is refused: Workers have no
// UDP sockets.
//
// Abuse limits: Origin must be this site; the HTML the Worker serves mints an
// IP-bound HMAC token (cookie + meta) that /wisp/ must present; per-IP rate
// limit on opens; no mail ports; no private, loopback or link-local addresses;
// a few streams at a time and a traffic cap per WebSocket. A Workers
// connection may have only 6 outbound sockets open at once (free plan); more
// wait for one to close. Origin alone is not enough: any client can send it.
import { connect } from "cloudflare:sockets";

const T_CONNECT = 1, T_DATA = 2, T_CONTINUE = 3, T_CLOSE = 4;
const R_NORMAL = 0x02, R_NETWORK = 0x03, R_INVALID = 0x41, R_UNREACHABLE = 0x42, R_TIMEOUT = 0x43, R_BLOCKED = 0x48, R_THROTTLED = 0x49;
const S_TCP = 0x01;
/** Packets the client may send on a stream before it must wait for CONTINUE. */
const BUFFER = 128;
/** Largest DATA payload sent (the client accepts packets up to 64 KiB). */
const MAX_PAYLOAD = 65536 - 5;
/** Streams open at once per WebSocket (outbound sockets: 6 per Worker request on the free plan). */
const MAX_STREAMS = 6;
/** Bytes either way per WebSocket before it is closed. */
const SESSION_BYTES = 128 * 1024 * 1024;
const CONNECT_TIMEOUT_MS = 10_000;
/** How long a page-issued relay token is valid (covers boot + reconnects). */
const WISP_TOKEN_TTL_S = 24 * 60 * 60;
/** Opens of /wisp/ per client IP in WISP_RATE_PERIOD_S. */
const WISP_RATE_LIMIT = 5;
const WISP_RATE_PERIOD_S = 60;
/** Mail submission and relay: never through this relay. */
const BLOCKED_PORTS = new Set([25, 465, 587, 2525]);

function packet(type, id, payload) {
	const b = new Uint8Array(5 + (payload?.length ?? 0));
	b[0] = type;
	new DataView(b.buffer).setUint32(1, id, true);
	if (payload) b.set(payload, 5);
	return b;
}
const u32 = (n) => { const b = new Uint8Array(4); new DataView(b.buffer).setUint32(0, n, true); return b; };

const clientIp = (req) => req.headers.get("CF-Connecting-IP") || "";

/** Addresses this relay must not reach: private, loopback, link-local, CGNAT, multicast, reserved. */
function blockedHost(host) {
	const h = host.toLowerCase().replace(/^\[|\]$/g, "");
	if (h === "localhost" || h.endsWith(".localhost") || h.endsWith(".local") || h.endsWith(".internal")) return true;
	const m = /^(\d+)\.(\d+)\.(\d+)\.(\d+)$/.exec(h);
	if (m) {
		const [a, b] = [Number(m[1]), Number(m[2])];
		return a === 0 || a === 10 || a === 127 || a >= 224 || (a === 100 && b >= 64 && b < 128) ||
			(a === 169 && b === 254) || (a === 172 && b >= 16 && b < 32) || (a === 192 && b === 168) ||
			(a === 198 && (b === 18 || b === 19));
	}
	if (h.includes(":")) return h === "::" || h === "::1" || /^f[cd]/.test(h) || /^fe[89ab]/.test(h) || /^ff/.test(h) || h.startsWith("::ffff:");
	return false;
}

function allowedOrigin(origin, env) {
	const list = String(env.ALLOWED_ORIGINS || "").split(",").map((s) => s.trim()).filter(Boolean);
	if (list.includes(origin)) return true;
	// local testing (wrangler dev)
	return /^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(origin) && env.ALLOW_LOCAL === "1";
}

function cookieGet(header, name) {
	for (const part of String(header || "").split(";")) {
		const i = part.indexOf("=");
		if (i < 0) continue;
		if (part.slice(0, i).trim() === name) return part.slice(i + 1).trim();
	}
	return "";
}

function b64urlEncode(bytes) {
	let s = "";
	for (const b of new Uint8Array(bytes)) s += String.fromCharCode(b);
	return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

function b64urlDecode(s) {
	const pad = "=".repeat((4 - (s.length % 4)) % 4);
	const bin = atob(s.replace(/-/g, "+").replace(/_/g, "/") + pad);
	const out = new Uint8Array(bin.length);
	for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
	return out;
}

async function hmacKey(secret) {
	return crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign", "verify"]);
}

async function mintWispToken(secret, ip) {
	const exp = Math.floor(Date.now() / 1000) + WISP_TOKEN_TTL_S;
	const key = await hmacKey(secret);
	const sig = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(`${ip}\n${exp}`));
	return `${exp}.${b64urlEncode(sig)}`;
}

async function wispTokenOk(secret, ip, token) {
	const m = /^(\d+)\.([A-Za-z0-9_-]+)$/.exec(token || "");
	if (!m || Number(m[1]) < Math.floor(Date.now() / 1000)) return false;
	try {
		const key = await hmacKey(secret);
		return crypto.subtle.verify("HMAC", key, b64urlDecode(m[2]), new TextEncoder().encode(`${ip}\n${m[1]}`));
	} catch {
		return false;
	}
}

/** Per-IP cap on relay opens. The WISP binding is the paid limiter; Cache API always runs too (WebSocket upgrades are a poor fit for the binding alone). */
async function wispAllowed(req, env) {
	const ip = clientIp(req) || "0";
	if (env.WISP?.limit) {
		try {
			const { success } = await env.WISP.limit({ key: ip });
			if (!success) return false;
		} catch { /* local / unset binding */ }
	}
	const cache = caches.default;
	const key = new Request(new URL(`/.wisp-rl/${encodeURIComponent(ip)}`, req.url));
	const now = Date.now();
	const hit = await cache.match(key);
	let n = 1, start = now;
	if (hit) {
		const [c, t] = String(await hit.text()).split(":");
		start = Number(t) || now;
		n = (Number(c) || 0) + 1;
		if (now - start > WISP_RATE_PERIOD_S * 1000) { n = 1; start = now; }
	}
	if (n > WISP_RATE_LIMIT) return false;
	await cache.put(key, new Response(`${n}:${start}`, {
		headers: { "Cache-Control": `max-age=${WISP_RATE_PERIOD_S}` },
	}));
	return true;
}

export default {
	async fetch(req, env) {
		const url = new URL(req.url);
		if (url.pathname === "/wisp/" || url.pathname === "/wisp") return relay(req, env, url);
		return page(req, env, url);
	},
};

async function page(req, env, url) {
	// One address for the site (OPFS storage, the relay's origin check and
	// search engines all go by origin): www and workers.dev visits to the
	// page move to CANONICAL_ORIGIN (not local testing)
	const canonical = env.CANONICAL_ORIGIN ? new URL(env.CANONICAL_ORIGIN) : null;
	const local = /^(localhost|127\.0\.0\.1)$/.test(url.hostname);
	if (canonical && !local && url.host !== canonical.host && (url.pathname === "/" || url.pathname === "/index.html"))
		return Response.redirect(`${canonical.origin}${url.pathname}${url.search}`, 301);
	const res = await env.ASSETS.fetch(req);
	if (!(url.pathname === "/" || url.pathname === "/index.html")) return res;
	const type = res.headers.get("content-type") || "";
	if (!type.includes("text/html")) return res;
	const headers = new Headers(res.headers);
	headers.set("Cache-Control", "private, no-store");
	headers.set("CDN-Cache-Control", "no-store");
	const ip = clientIp(req);
	let token = "";
	if (env.WISP_SECRET && ip) {
		token = await mintWispToken(env.WISP_SECRET, ip);
		headers.append("Set-Cookie", `wisp=${token}; HttpOnly; Secure; SameSite=Strict; Path=/wisp; Max-Age=${WISP_TOKEN_TTL_S}`);
	}
	const beacon = String(env.CF_BEACON_TOKEN || "").trim();
	return new HTMLRewriter()
		.on("head", {
			element(e) {
				if (token) e.append(`<meta name="undroid-wisp" content="${token}">`, { html: true });
			},
		})
		.on("body", {
			element(e) {
				if (beacon)
					e.append(`<script type="module" src="https://static.cloudflareinsights.com/beacon.min.js" data-cf-beacon='${JSON.stringify({ token: beacon })}'></script>`, { html: true });
			},
		})
		.transform(new Response(res.body, { status: res.status, headers }));
}

async function relay(req, env, url) {
	if (req.headers.get("Upgrade")?.toLowerCase() !== "websocket")
		return new Response("Wisp relay: WebSocket only\n", { status: 426 });
	if (!allowedOrigin(req.headers.get("Origin") || "", env)) return new Response("forbidden\n", { status: 403 });
	if (!(await wispAllowed(req, env))) return new Response("rate limited\n", { status: 429 });
	const local = env.ALLOW_LOCAL === "1" && /^(localhost|127\.0\.0\.1)$/.test(new URL(req.url).hostname);
	if (!local) {
		if (!env.WISP_SECRET) return new Response("relay misconfigured\n", { status: 503 });
		const presented = url.searchParams.get("t") || cookieGet(req.headers.get("Cookie"), "wisp");
		if (!(await wispTokenOk(env.WISP_SECRET, clientIp(req), presented)))
			return new Response("forbidden\n", { status: 403 });
	}
	const [client, server] = Object.values(new WebSocketPair());
	server.accept();
	session(server);
	return new Response(null, { status: 101, webSocket: client });
}

function session(ws) {
	const streams = new Map();
	let bytes = 0;
	let closed = false;
	const send = (b) => {
		if (closed) return;
		try { ws.send(b); } catch { closed = true; }
	};
	const count = (n) => {
		bytes += n;
		if (bytes > SESSION_BYTES && !closed) {
			for (const id of streams.keys()) send(packet(T_CLOSE, id, Uint8Array.of(R_THROTTLED)));
			closed = true;
			try { ws.close(1008, "traffic limit"); } catch {}
		}
	};
	const finish = (id, reason) => {
		const st = streams.get(id);
		if (!st) return;
		streams.delete(id);
		send(packet(T_CLOSE, id, Uint8Array.of(reason)));
		try { st.socket?.close(); } catch {}
	};

	send(packet(T_CONTINUE, 0, u32(BUFFER)));

	// Binary messages may come as an ArrayBuffer, a view or a Blob (reading a
	// Blob is asynchronous): a queue keeps them in order
	const bytesOf = (d) => d instanceof ArrayBuffer ? new Uint8Array(d)
		: ArrayBuffer.isView(d) ? new Uint8Array(d.buffer, d.byteOffset, d.byteLength)
		: typeof d?.arrayBuffer === "function" ? d.arrayBuffer().then((b) => new Uint8Array(b)) : null;
	let inbox = Promise.resolve();
	ws.addEventListener("message", (ev) => {
		if (closed || typeof ev.data === "string") return;
		const got = bytesOf(ev.data);
		if (!got) return;
		inbox = inbox.then(() => got).then(handle).catch(() => {});
	});
	function handle(data) {
		if (closed || data.length < 5) return;
		const type = data[0];
		const id = new DataView(data.buffer, data.byteOffset).getUint32(1, true);
		if (type === T_CONNECT) open(id, data);
		else if (type === T_DATA) write(id, data.subarray(5));
		else if (type === T_CLOSE) {
			const st = streams.get(id);
			if (st) { streams.delete(id); try { st.socket?.close(); } catch {} }
		}
	}
	const end = () => {
		closed = true;
		for (const st of streams.values()) try { st.socket?.close(); } catch {}
		streams.clear();
	};
	ws.addEventListener("close", end);
	ws.addEventListener("error", end);

	function open(id, data) {
		if (data.length < 9 || streams.has(id)) return send(packet(T_CLOSE, id, Uint8Array.of(R_INVALID)));
		const kind = data[5];
		const port = data[6] | (data[7] << 8);
		const host = new TextDecoder().decode(data.subarray(8));
		if (kind !== S_TCP) return send(packet(T_CLOSE, id, Uint8Array.of(R_INVALID)));
		if (!host || port === 0 || BLOCKED_PORTS.has(port) || blockedHost(host)) return send(packet(T_CLOSE, id, Uint8Array.of(R_BLOCKED)));
		if (streams.size >= 4 * MAX_STREAMS) return send(packet(T_CLOSE, id, Uint8Array.of(R_THROTTLED)));
		const st = { socket: null, chain: null, written: 0, pending: 0 };
		streams.set(id, st);
		let socket;
		try {
			socket = connect({ hostname: host, port }, { allowHalfOpen: false });
		} catch {
			return finish(id, R_UNREACHABLE);
		}
		st.socket = socket;
		const timeout = new Promise((_, reject) => setTimeout(() => reject(new Error("timeout")), CONNECT_TIMEOUT_MS));
		const opened = Promise.race([socket.opened, timeout]);
		const writer = socket.writable.getWriter();
		st.chain = opened.then(() => {});
		opened.then(async () => {
			// socket -> page
			const reader = socket.readable.getReader();
			for (;;) {
				const { value, done } = await reader.read();
				if (done || !streams.has(id)) break;
				for (let off = 0; off < value.length; off += MAX_PAYLOAD) {
					const part = value.subarray(off, off + MAX_PAYLOAD);
					count(part.length);
					send(packet(T_DATA, id, part));
				}
			}
			finish(id, R_NORMAL);
		}).catch((e) => finish(id, /timeout/.test(String(e?.message)) ? R_TIMEOUT : streams.has(id) && st.written === 0 ? R_UNREACHABLE : R_NETWORK));
		st.writer = writer;
	}

	function write(id, payload) {
		const st = streams.get(id);
		if (!st) return;
		count(payload.length);
		st.pending++;
		// page -> socket, in order; more credit after each quarter of the buffer
		st.chain = st.chain.then(async () => {
			await st.writer.write(payload.slice());
			st.written++;
			st.pending--;
			if (st.written % (BUFFER / 4) === 0) send(packet(T_CONTINUE, id, u32(Math.max(0, BUFFER - st.pending))));
		}).catch(() => finish(id, R_NETWORK));
	}
}
