# Linux build environment for unkernel's kernel (kernel/build.sh needs a
# Linux host: ELF tools, a case-sensitive file system). Mirrors upstream's
# release CI: Ubuntu 24.04, clang 22 from apt.llvm.org, Zig 0.16, Node 24.
FROM ubuntu:24.04
ARG DEBIAN_FRONTEND=noninteractive
RUN apt-get update -q && apt-get install -y -q --no-install-recommends \
      ca-certificates curl gnupg git xz-utils zstd bzip2 gzip tar \
      gcc g++ make cmake ninja-build flex bison bc m4 python3 perl patch \
      e2fsprogs meson pkg-config file rsync \
 && install -d -m 0755 /etc/apt/keyrings \
 && curl -fsSL https://apt.llvm.org/llvm-snapshot.gpg.key > /etc/apt/keyrings/apt.llvm.org.asc \
 && echo "deb [signed-by=/etc/apt/keyrings/apt.llvm.org.asc] http://apt.llvm.org/noble/ llvm-toolchain-noble-22 main" \
      > /etc/apt/sources.list.d/llvm-22.list \
 && apt-get update -q && apt-get install -y -q --no-install-recommends clang-22 lld-22 llvm-22 \
 && rm -rf /var/lib/apt/lists/*
ENV PATH=/usr/lib/llvm-22/bin:/opt/zig:/opt/node/bin:$PATH
RUN curl -fsSL https://ziglang.org/download/0.16.0/zig-aarch64-linux-0.16.0.tar.xz | tar -xJ -C /opt \
 && mv /opt/zig-aarch64-linux-0.16.0 /opt/zig \
 && curl -fsSL https://nodejs.org/dist/latest-v24.x/ | grep -o 'node-v24[0-9.]*-linux-arm64.tar.xz' | head -1 \
      | xargs -I{} curl -fsSL https://nodejs.org/dist/latest-v24.x/{} | tar -xJ -C /opt \
 && mv /opt/node-v24* /opt/node
WORKDIR /src
