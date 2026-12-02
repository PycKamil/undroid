# Undroid

Android 13, in the tab. [LineageOS 20](https://lineageos.org/) runs on a Linux kernel compiled to WebAssembly, with its own display. Nothing is streamed from a server.

**[Try it](https://undroid.dev)**

Made by [@KamilPyc](https://x.com/KamilPyc). The kernel in the browser is [unkernel](https://unkernel.dev) by [@_pi0_](https://x.com/_pi0_).

A current Chrome, Edge, Firefox or Safari. The page needs WebGL 2 and cross-origin isolation, which this server sets. There are no Google apps and no Google Play, and 32-bit APKs do not run.

## Run it

Node 24 or newer.

```sh
npm install
npm run fetch-alpine
npm run dev
```

The page is at <http://127.0.0.1:8788/>. `fetch-alpine` downloads the Alpine image this version of unkernel publishes and puts it in `distros/`. The filename is pinned in `web/android.js`.

Booting Android also needs the kernel and the system images. Those are built, and they are not in this repo. `npm run dev` prints whichever of these are missing:

| file | where |
| --- | --- |
| `kernel.wasm`, `base.cpio` | `run/` |
| `system.img`, `vendor.img` | `run/` |
| `data-preboot-10.kwsparse.gz` | `run/` |
| `alpine-b7f5c84d35dbcb99.erofs` | `distros/` |

How to build the kernel and the Waydroid images is [docker/README.md](docker/README.md). The kernel patches are `patches/kernel/` and `patches/unkernel/`. When the images exist, copy them into `run/` and start the server again.

The first visit downloads the system and vendor images. The browser keeps what it read, so the next visit does not download them again. `/data` stays in the browser too (OPFS, or IndexedDB in a private window), so the phone you set up is the one that comes back.

On localhost the guest has no network. The public site relays its TCP through `cloudflare/worker.js`.

`UNDROID_OPEN=0` serves without opening a browser. `UNDROID_PORT` changes the port.

### The page

| query | |
| --- | --- |
| `cpus=2` or `cpus=4` | vCPUs. Default 4. |
| `mem=1024` or `mem=2048` | guest RAM in MiB. Default 1024. |
| `net=0` | do not attach a network relay |
| `wayland=0` | scan out through KMS instead of Wayland |
| `idle=1` | draw the page and do not boot |

## What is in the box

`web/` is the page. It boots unkernel with the Android kernel, an Alpine initramfs, read-only `system.img` and `vendor.img`, and a writable `/data` disk filled from a small template on the first boot. The scripts in `docker/` are copied into the guest and start Android: init, graphics, the network, the WebView installer. The display is WebGL (virgl). When the vendor image contains [wland](https://github.com/pithings/wland), frames go over Wayland instead.

The images are Waydroid's LineageOS 20 builds. Those are redistributable. The Google system image is not, and this project does not use it.

## Hosting

`npm run build` writes `.build/site`. The disk images are cut into 1 MiB pieces, because a static host that ignores HTTP Range cannot serve them whole. The page's service worker reads the pieces and keeps them. `npm run deploy` publishes the site and the `/wisp/` relay with [Wrangler](https://developers.cloudflare.com/workers/wrangler/). The routes are `undroid.dev` and `www.undroid.dev`, in `wrangler.jsonc`.

`npm run preview` serves that build the same way.

## License

MIT, for the page, the scripts and the worker. See [LICENSE](LICENSE).

The patches under `patches/kernel/` are changes to the Linux kernel, which is GPL-2.0-only. [unkernel](https://github.com/pithings/unkernel) is MIT and GPL-2.0-only. [wland](https://github.com/pithings/wland) is MPL-2.0 AND MIT. LineageOS and the packages inside the images keep their own licenses.

Android is a trademark of Google LLC. LineageOS is a trademark of the LineageOS Project.
