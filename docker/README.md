# Android on unkernel: build and bring-up

unkernel's `kernel/build.sh` needs a Linux host, so the kernels are built in
Docker (Colima). The source and build outputs live in the Docker volume
`unkernel-work` (the kernel tree needs a case-sensitive file system).

## Build

```sh
# image: Ubuntu 24.04, clang 22, Zig 0.16, Node 24 (as upstream's release CI)
docker build -f docker/kernel-build.Dockerfile -t undroid-kernel-build docker

# first time: unkernel's source, at the commit this package pins (the suffix
# of the unkernel version in package.json), then the toolchain, the kernel
# and the base initramfs (~30-40 min on 4 CPUs)
git clone --filter=blob:none https://github.com/pithings/unkernel.git .build/unkernel-src
git -C .build/unkernel-src checkout 3ef745b
docker volume create unkernel-work
docker run --rm -v "$PWD/.build/unkernel-src:/host:ro" -v unkernel-work:/src undroid-kernel-build \
  rsync -a --exclude node_modules /host/ /src/
docker run --rm -v unkernel-work:/src undroid-kernel-build bash -c \
  'zig build -Dkwemu-jit=true && KW_SMP=0 kernel/build.sh kernel && KW_SMP=0 kernel/build.sh base'

# apply our patches and build both kernels
docker run --rm -v unkernel-work:/src -v "$PWD/patches:/p:ro" undroid-kernel-build bash -c \
  'git -C vendor/src/linux-wasm-kernel am /p/kernel/*.patch && git apply /p/unkernel/*.patch &&
   KW_SMP=0 kernel/build.sh kernel && kernel/build.sh android'
```

Two kernels come out of the same tree:

| Kernel | Config | Output | Size (lowered / gzip -9) |
| --- | --- | --- | --- |
| default (the page's, Linux distros) | `kw_defconfig` | `vendor/build/kernel/vmlinux32.wasm` | 8.29 MB / 2.73 MB, as upstream |
| Android | `kw_defconfig` + `kw_android.config` | `vendor/build/kernel-android/vmlinux32.wasm` | 10.75 MB / 3.59 MB |

The patches:

- `patches/unkernel/0001`: kwemu top-byte-ignore (bionic tags heap pointers;
  only the TLB-miss path changes, so untagged code runs as before).
- `patches/unkernel/0002`: `kernel/build.sh android`.
- `patches/kernel/0001-0003` (both kernels): a park point for kauditd, the
  tagged-address ABI, `mmap_rnd_compat_bits` and efficient unaligned access.
- `patches/kernel/0004`: the `selinux_permissive` boot parameter (writes to
  `/sys/fs/selinux/enforce` succeed and change nothing).
- `patches/kernel/0005`: `kw_android.config`: binder/binderfs, eBPF, SELinux
  (default LSM), audit, cgroup controllers, `ANON_VMA_NAME`, IPv6 with policy
  routing, netfilter (legacy iptables and ip6tables tables, the matches and
  targets netd uses, XFRM for `-m policy`), socket destroy, tc with BPF.

No new wasm imports in either kernel.

## Android 13 images

- System: the arm64 GSI, `system.img` from
  `aosp_arm64-exp-TQ3A.230805.001.A3-10454027-66e107ed.zip` (sha256
  `66e107edaf84b74ba1572be9a4216bf7ae45b3b7f0b516ba2b7aa365ba763905`, from
  developer.android.com/topic/generic-system-image/releases).
- Vendor: the vendor partition of the AOSP emulator image
  `arm64-v8a-33_r02.zip` (sha1 `69883e92b77f8705af135ee86e1d87589f8f113e`,
  dl.google.com/android/repository/sys-img/android/): same VNDK 33, software
  HALs (KeyMint, gatekeeper, health, power, ...), a device manifest and a
  vendor SELinux policy. Extract the GPT partition named `vendor` as
  `emu-vendor.img`, then `android-vendor.sh emu-vendor.img vendor.img` edits
  it with debugfs (keeping SELinux labels): `ro.zygote=zygote64` (kwemu runs
  AArch64 only), `ro.apex.updatable=false` (the GSI's flattened APEXes),
  `ro.crypto.state=unencrypted`, an empty `fstab.ranchu`, and
  `/etc/init/unkernel.rc`, which disables what cannot run yet (surfaceflinger
  and the composer: no OpenGL ES driver; the emulator HALs that need its
  virtual devices) so their deaths do not restart zygote.

Both go in the volume as `android/system.img` and `android/vendor.img`.

## Boot

```sh
docker run --rm -v unkernel-work:/src -v "$PWD/distros:/distros:ro" -v "$PWD/docker:/host:ro" \
  undroid-kernel-build node js/cli.ts --kernel vendor/build/kernel-android/vmlinux32.wasm \
  --distro /distros/alpine-2b4d5ce3a4eaec57.erofs \
  --disk android/system.img:ro --disk android/vendor.img:ro \
  --append "printk.devkmsg=on log_buf_len=16M selinux_permissive androidboot.hardware=ranchu" \
  --mount /host:/mnt/host:ro --user root --mem 2048 --no-net --timeout 600 \
  --input 'sleep 1; /mnt/host/android-init.sh 240; /mnt/host/android-status.sh; poweroff\n'
```

The guest is Alpine. `android-init.sh` assembles the Android root (system.img,
vendor.img, `/dev`, binderfs, `/data` on tmpfs), then in new PID and mount
namespaces makes it the real root (`pivot_root`) and execs Android's
`init selinux_setup`: init compiles and loads the SELinux policy (permissive,
`selinux_permissive`), then runs its second stage as PID 1 (its reboot ends
only the namespace). The script then reports init's log, processes,
properties, binder services, crashes and tombstones, and runs `hello.dex`
(`make-hello-dex.py`) on ART.

Inspection scripts (run in the guest after `android-init.sh`; they enter
init's namespaces with `nsenter -t <init> -m -p -r`): `android-status.sh`
(Java processes, zygote and system_server log), `android-ss.sh` (the first
system_server's log), `android-restarts.sh` (service deaths and onrestart
actions), `android-netd.sh` (netd's log), `android-cycle.sh` (one zygote
cycle). `android-chroot.sh` and `android-apex.py` run Android binaries
without init (an earlier stage of the bring-up). `android-smoke.c` checks
binder, eBPF and SELinux from a plain Linux guest on the Android kernel.

## Status (2026-11-30)

- init boots through all stages; apexd, linkerconfig, derive_classpath,
  bpfloader (every BPF program), logd, servicemanager, hwservicemanager,
  vold, keystore2 with the software KeyMint, netd (full iptables and
  ip6tables setup), statsd and about 25 vendor HALs run.
- zygote64 preloads 16,430 classes in about 4.5 s and forks system_server,
  which starts its bootstrap services (ActivityManager, PowerManager,
  ThermalManager, Lights, ...) and then waits in DisplayManagerService for
  SurfaceFlinger. Its watchdog restarts it while it waits.
- Graphics (step 4, 2026-12-01): first light. surfaceflinger renders the
  boot animation (Mesa llvmpipe in Node) and our composer shows it on
  virtio-gpu through KMS; `{fb=FILE}` captures it.
- ART runs Java: `dalvikvm64 -cp hello.dex Hello`, interpreter and JIT.
- Tests: kwtest gives the same result on both kernels as on the stock one
  (`vregs` fails on all three under Docker: preemption timing); `zig build
  test` passes; Alpine and snapshots work on both kernels. A park cycle
  right after running a binary from a 9p `--mount` returns EBUSY on the stock
  kernel too (a kworker in D state).

## Graphics (step 4)

```sh
# vendor-gfx.img: the emulator vendor + Waydroid's graphics stack + our composer
hwc/build.sh /src/android/hwc          # in the container (NDK r30 sysroot in /src/ndk)
HWC=hwc/hwcomposer.unkernel.so docker/android-vendor.sh emu-vendor.img vendor-gfx.img waydroid-vendor.img
# boot as above with --disk android/vendor-gfx.img:ro --gpu --display=540x960,
# and {fb=/src/android/frame.ppm} in --input to save the screen
```

- Waydroid's LineageOS 20 arm64 vendor image
  (`lineage-20.0-20261022-MAINLINE-waydroid_arm64-vendor.zip`, sha256
  `89d5fb9a5c977adcc9fc7755483d3762c397b9c8579524f9d1df052b51c83fb3`, from
  ota.waydro.id) gives Mesa 26.0.8 (EGL/GLES; virgl, llvmpipe), LLVM 22,
  libdrm and the minigbm gralloc (allocator and mapper 4.0, gbm_mesa).
  `android-deps.py` lists what they need.
- `hwc/hwcomposer_unkernel.c`: our HWC2 module (composer 2.1 to 2.4). One
  display from the virtio-gpu connector; surfaceflinger composes everything
  with GLES (client composition); the client target is shown with KMS on
  /dev/dri/card0. virtio-gpu scans out only XRGB8888/ARGB8888 and
  surfaceflinger renders RGBA, so the module copies each frame with R and B
  swapped into one of two XRGB8888 dumb buffers. Vsync is a 60 Hz timer.
  Built with Ubuntu's clang against the NDK's bionic sysroot and AOSP 13's
  libhardware headers (`hwc/include`).
- What it took on the Android side (android-vendor.sh): `ro.hardware.egl=mesa`,
  `ro.hardware.gralloc=minigbm`, `ro.hardware.hwcomposer=unkernel`,
  `gralloc.gbm.device=/dev/dri/card0` (Mesa's GBM falls back to kms_swrast
  and dumb buffers there; renderD128 needs 3D, which Node has not), the
  allocator started only after the composer holds card0 (DRM master),
  `sys.use_memfd=true` after init.rc's post-fs-data (no ashmem in mainline
  kernels: composer FMQs fail without it), `service.sf.prime_shader_cache=0`.

## Home screen (2026-12-01)

Android 13 boots to Launcher3 (`docs/android-home-screen.png`) on the SMP
Android kernel, 4 CPUs, in about 5 minutes (Node in Docker on Colima,
software rendering):

```sh
kernel/build.sh android-smp     # kw_defconfig + kw_smp.config + kw_android.config
# data.img: a 4 GB sparse ext4 labelled "data" (persistent /data)
node js/cli.ts --kernel vendor/build/kernel-android-smp/vmlinux32.wasm --cpus 4 \
  --distro .../alpine.erofs --disk android/system.img:ro --disk android/vendor-gfx.img:ro \
  --disk android/data.img --gpu --display=540x960 --sound \
  --append "printk.devkmsg=on log_buf_len=16M selinux_permissive androidboot.hardware=ranchu" ...
```

What the boot needed beyond step 4's graphics (all in android-vendor.sh and
android-chroot.sh unless noted):

- no boot animation (`debug.sf.nobootanimation=1`): its 60 fps of software
  rendering starved zygote;
- an ext4 /data disk (`data.img`), and `trigger nonencrypted` at late-fs: with
  /data mounted before init, nothing else starts the main and late_start
  classes (installd, ...), and without installd SettingsProvider has no data
  directory;
- the sensors HAL undeclared (it needs the emulator's pipe), so sensorservice
  runs without sensors instead of the framework waiting for it;
- `media` (mediaserver) stopped: it exits 127 at once and init restarted it
  without pause;
- `xt_quota2` in the kernel (patches/kernel/0006, from Android's common
  kernel): netd's global data alert;
- `ro.hw_timeout_multiplier=10` and more CPUs (`android-smp`): on one CPU the
  watchdog killed system_server.

The "There's an internal problem with your device" dialog (Android's VINTF
check, Build.isBuildConsistent) is gone: Android's init runs in its own UTS
namespace with release `5.4.250-unkernel` (kernel UTS_NS_OSRELEASE) and
reads a /proc/config.gz written at boot (PROC_CONFIG_GZ_WRITABLE) that
`android-kconfig.py` makes from the kernel's .config plus the 117 options the
level-5 matrix requires for 5.4.61. Both are deliberate overrides for that
check only; the rest of the system sees the real kernel.

Open:
Bluetooth's crash, input (taps/keys), GPU rendering in the browser (virgl),
precompiled framework code (about 4 minutes of every 1-CPU boot is bytecode
verification).

## Browser with GPU rendering (2026-12-01)

`npm run dev` serves the page. The built images live in `run/`
(`kernel.wasm`, `base.cpio`, `system.img`, `vendor.img`, the `/data`
template). The page boots in a worker (4 CPUs), with `gl` and `gpu`: Mesa
in Android renders through virgl on the browser's WebGL 2, the composer
scans out the client target as it is (patches/kernel/0007: virtio-gpu takes
ABGR/XBGR), and the canvas paints the scanout.

Wayland: with wland's relay in the vendor image (`WLANDR=wlandr` to
waydroid-vendor.sh; the static `--link` build, wlandr
0.1.0-261125-0023837, is `android/wlandr` in the volume), android-init.sh
starts it outside Android at /dev/wayland/wayland-0 and the composer logs
`opened (wayland)`: client targets go to wland on the page as
zwp_linux_dmabuf_v1 buffers (zero-copy virtio-gpu), with vsync from the
page's frames. `?wayland=0` on the page, or a vendor image without wlandr,
falls back to KMS.

## Persistence, Bluetooth and networking (2026-12-01)

- /data persists in the browser: the page's data disk keeps the guest's
  writes in OPFS (IndexedDB in a private window). A boot counter on /data
  read 2 on the second launch.
- Bluetooth: with the feature files emptied and `android.hardware.bluetooth`
  removed from handheld_core_hardware.xml, nothing starts the stack (no more
  `bt_hci_ != nullptr` aborts).
- Network: eth0 is unkernel's kwnet on the SDK's user-mode stack (DHCP gives
  10.0.2.15/24, gateway 10.0.2.2, DNS 10.0.2.3; TCP to the internet, no
  UDP beyond DNS, no IPv6). The vendor declares `android.hardware.ethernet`,
  so EthernetService runs Android's own DHCP client on eth0, which
  android-init.sh leaves unconfigured. The emulator's
  `goldfish_overlay_connectivity_gsi.apk` is removed: its
  `config_ethernet_interfaces` ("eth0;11,12,14;;") makes eth0 a restricted
  network no app request matches. NetworkMonitor validates it (DNS, HTTP and
  HTTPS generate_204). In Node TCP goes straight to host sockets; on the
  site it goes through the Wisp relay at `/wisp/` (`cloudflare/worker.js`).
  `android-net.sh` reports it.

## Waydroid base: LineageOS 20, redistributable (2026-12-01)

The Google images (the GSI's system.img and the emulator's vendor image)
may not be redistributed (Android SDK License 3.4; the GSI page: "You
shouldn't redistribute GSIs"), so the system is now Waydroid's: LineageOS 20
(Android 13), open source and published by Waydroid. Sizes after dropping
the unused 32-bit trees (`android-strip32.sh`): system.img 1,744 MiB
(515 MiB gzip), vendor.img 336 MiB (81 MiB gzip). Vanilla Waydroid was
1,903 MiB / 448 MiB.

```sh
# .build/android/: lineage-20.0-20260927-VANILLA-waydroid_arm64-system.zip
# and lineage-20.0-20261022-MAINLINE-waydroid_arm64-vendor.zip from
# sourceforge.net/projects/waydroid (images/system/lineage/waydroid_arm64,
# images/vendor/waydroid_arm64); system.img and waydroid-vendor.img unzipped
# into the volume's android/
cd /src/android
SYSTEM_IMG=system.img HWC=hwc/hwcomposer.unkernel.so /d/waydroid-vendor.sh waydroid-vendor.img vendor.img
/d/android-strip32.sh system.img vendor.img
truncate -s 4G data.img && mkfs.ext4 -q -L data -O ^metadata_csum data.img
# boot: --disk android/system.img:ro --disk android/vendor.img:ro
#   --disk android/data.img --append "... androidboot.hardware=waydroid ..."
```

What Waydroid's host tool normally does, done here instead:
- `android-chroot.sh` mounts binderfs and opens its nodes (0666): Waydroid's
  init.rc leaves binder to its host.
- `waydroid-vendor.sh` writes the props of Waydroid's waydroid.prop into
  build.prop (minigbm_gbm_mesa gralloc, Mesa EGL, `ro.vndk.lite`).

kwemu runs AArch64 only and Waydroid's images are 64/32-bit:
- `android-strip32.sh` deletes `/system/lib`, flattened APEX `lib/`,
  `/vendor/lib` (32-bit Mesa), `oat/arm`, and ELF32 binaries (app_process32,
  the 32-bit linker, drmserver, mediaserver, 32-bit HAL services);
- build.prop sets the ABI lists to arm64-v8a explicitly and `ro.zygote=zygote64`;
- android-init.sh binds a primary-only `init.zygote64_32.rc` (there is no
  init.zygote64.rc), an init.rc without the 32-bit BoringSSL self-tests
  (their failure reboots), and an init.waydroid.rc whose 32-bit audio HAL
  services run `true`;
- the vendor's 32-bit BoringSSL test is dropped, the 32-bit services
  (drmserver, mediaserver, CAS, OMX) are stopped at early-init;
- audio: its HAL is loaded in audioserver (passthrough, `arch="32+64"`) from
  the 64-bit implementations, with AOSP's stub primary module
  (`ro.hardware.audio.primary=default`, no sound); the VNDK libraries the
  implementations need (libfmq, libaudioutils, ...) are copied to
  /vendor/lib64 for audioserver's sphal namespace.

Declared HALs nothing serves here are removed from the manifest, since a
client's getService() waits for a declared HAL: Waydroid's own (display,
window, task, clipboard), camera, sensors, CAS, OMX. The composer is ours
(hwcomposer.unkernel) instead of Waydroid's (Wayland).

android-init.sh also binds /dev/null over /proc/sysrq-trigger in Android's
namespace: init's fatal path (a critical service crashing in a loop) ends
with sysrq "c", which crashed the whole machine. `KMSG=1` keeps kernel
messages on the console.

Result in Node (4 CPUs, llvmpipe): first boot on a blank /data,
boot_completed and Launcher3 at about 11 minutes; no crash loops; ethernet
validated (ping, DNS, HTTP 204).

## Pre-booted /data (2026-12-01)

The page's data.img is booted once in Node and shut down cleanly
(`android-preboot.sh`), so a visitor's first boot skips Android's first-boot
work and starts from a set-up /data (163 MB used of 4 GB, 64 MB sparse):

```sh
cd /src/android && truncate -s 4G data-preboot.img && mkfs.ext4 -q -L data -O ^metadata_csum data-preboot.img
# boot as above with --disk android/data-preboot.img and
#   --input "/mnt/host/android-preboot.sh 1800 120; poweroff\n"
cp --sparse=always data-preboot.img .../web/data.img   # then: fallocate --dig-holes
```

Every visitor starts from the same /data: the same Android ID, keystore and
adb keys. Fine for a demo, not for a product. The page's IndexedDB overlay
key (`persist: "waydroid-data-preboot-1"`) names this image: a new data.img
needs a new key, since an overlay only fits the image it was written on.

In the browser (4 CPUs, virgl on WebGL 2): boot_completed and Launcher3 in about
2 minutes (docs/android-waydroid-home.png), ethernet validated. A first
boot on a blank /data did not reach the launcher in 20 minutes there.

## Boot time (2026-12-01)

`android-timeline.sh` (also in the page's reports, `timeline-NN.txt`) prints
when init's services started (ro.boottime.*) and Android's boot milestones,
in seconds since the kernel started. Pre-booted /data, 4 CPUs:

| milestone                 | Node (llvmpipe) | browser (virgl, returning) |
|---------------------------|-----------------|------------------------|
| zygote starts             | 5.3             | 4.4                    |
| zygote preload            | 7.7 - 12.9      | 7.4 - 11.9             |
| system_server runs        | 14.4            | 13.3                   |
| activity manager ready    | 19.9            | 18.7                   |
| screen enabled            | 24.3            | 21.1                   |
| boot animation done       | 29.3            | 26.0                   |
| launcher resumed          | 42.1            | 29.7                   |

Fixed: vold tears down every mount under /mnt at start; the old root
pivot_root left at /mnt/.oldroot is busy, so it retried for 20 s while init
waited on `vdc checkpoint markBootAttempt`. The old root now goes under
/debug_ramdisk, which init detaches itself (launcher 65 s -> 42 s in Node).

A boot reads about 700 MB from the disks (the page's `blk=` stat): free
locally, but over the network the main cost of a hosted page on a first
visit. The SDK's HTTP disks keep no read cache of their own, but on the
hosted page the service worker (sw.js, see Hosting below) keeps every piece
it read in the Cache API, so a return visit downloads only what it has not
read before. Pieces of an image's older versions are deleted when the page
loads that image's manifest.

## Installing APKs (2026-12-01)

Drop .apk files on the page (or use its "Install APK…" button): each is
copied into Android's /data/local/tmp in 8 MB pieces and installed with
`cmd package install -r -g` (`android-install.sh`); the result shows on the
screen. Only APKs with arm64-v8a native code (or none) install: kwemu runs
64-bit ARM only. The app passes file drops to the page
(`disable_drag_drop_handler`). Test hook: `installapk=URL@S` (F-Droid,
12 MB: copied and installed in about 1.3 s).

## /data in OPFS (2026-12-01)

/data is the SDK's persistent data disk (`kind: "data"`), kept in the
visitor's browser: in OPFS (the browser's file storage for sites; faster
than IndexedDB for Android's many writes) where it is allowed, else in
IndexedDB (a private window). A first visit fills it from the template, the
pre-booted /data as a gzipped kwsparse image (3.3 MiB for 64 MiB of
blocks); later visits find the saved disk (`dataDiskInfo`) and skip the
download. data.img is no longer served.

```sh
node scripts/make-data-template.mjs data-preboot.img run/data-preboot-1.kwsparse.gz
```

A new template needs a new `DATA.version` (and file name) in android.js:
a saved disk is only ever the one its version names. One tab at a time
owns /data (a Web Lock); a second tab says so instead of booting. Test
option: `data=idb` forces IndexedDB.

Tested in headless Chrome over the DevTools protocol (fresh profile): OPFS
disk created from the template in about 1 s, Android's window at 30 s;
the same profile's second boot reused the saved disk (boot number 2, no
template download); IndexedDB fallback; a second tab refused.

## Hosting: undroid on Cloudflare (2026-12-01)

Live at https://undroid.dev (Cloudflare Workers static
assets, the successor of Pages; free plan: unlimited static requests, files
of at most 25 MiB, 20,000 per version).

```sh
node scripts/build-site.mjs      # .build/site: the page, SDK, wland, kernel, scripts, template, images as pieces
npx wrangler deploy              # wrangler.jsonc: name "undroid", assets .build/site; uploads changed files only
```

The disk images (system, vendor, Alpine) are 1 MiB pieces under
img/NAME/VERSION/ with a manifest img/NAME.json (all-zero pieces are not
stored); the page's service worker (sw.js) answers the SDK's Range reads
from them, downloads 8 pieces ahead after a miss, and keeps every piece in
the Cache API. Cloudflare's static assets ignore Range requests, so the
images can only be read this way. `_headers` sets cross-origin isolation.

Measured from here (headless Chrome, software GL): a first visit ready in
88 s (about 1 GB of pieces fetched); a return visit in 35 s with no
downloads. The guest's network is the relay in the next section.

## Internet on the site: a Wisp relay in the Worker (2026-12-01)

`cloudflare/worker.js` is the `undroid` Worker: the static files are served
before it runs (assets binding), and /wisp/ is a Wisp v1 relay that opens
Android's TCP connections with Workers' connect(). The page uses it when it
is hosted (`wss://<site>/wisp/`; `net=0` turns it off). DNS needs nothing
from the relay (the SDK sends host names). UDP is refused (Workers have no
UDP sockets).

Abuse limits: WebSockets only from `ALLOWED_ORIGINS` (wrangler.jsonc vars;
add a custom domain there), no mail ports (25, 465, 587, 2525), no
private/loopback/link-local/CGNAT/multicast addresses, a 512 MiB cap per
session, at most 24 streams per session (6 sockets open at once per
Worker request on the free plan; more wait).

Workers' binary WebSocket messages can arrive as Blobs: the relay reads
them through an ordered queue.

Measured live: Android validates its network (DNS, HTTP 204). Workers
cannot open TCP connections to Cloudflare's own address ranges, so sites
behind Cloudflare (example.com, cloudflare.com, discord.com, ...) are
unreachable from Android on the site; others (Wikipedia, GitHub, Google)
work.

## undroid.dev (2026-12-01)

The site's address is https://undroid.dev, a zone in the same Cloudflare
account: wrangler.jsonc attaches undroid.dev and www.undroid.dev to the
Worker as custom domains (Cloudflare makes the DNS records and
certificates). The Worker sends visits to the page on any other host (www,
the workers.dev hostname) to `CANONICAL_ORIGIN` with a 301, running
first only for `/` and `/index.html` (`run_worker_first`), so static files
stay free. `ALLOWED_ORIGINS` (the relay) lists undroid.dev; build-site.mjs
uses it for canonical, Open Graph and sitemap URLs (`SITE_ORIGIN`
overrides). A .dev domain is HTTPS-only (HSTS preload), which the site
needs anyway (OPFS, service worker, cross-origin isolation).
