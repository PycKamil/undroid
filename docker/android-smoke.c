// SPDX-License-Identifier: GPL-2.0-or-later
// Guest smoke test for the kernel features Android needs: binder (one
// transaction and reply between two processes through binderfs), eBPF (a map
// and a socket filter on the interpreter) and SELinux (selinuxfs).
// Build: zig cc -target aarch64-linux-musl -static -O2 -o android-smoke android-smoke.c
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>
#include <linux/android/binder.h>
#include <linux/android/binderfs.h>
#include <linux/bpf.h>

static int fails;
#define CHECK(cond, ...) do { errno = 0; int ok_ = (cond); int e_ = errno; \
	printf(ok_ ? "ok   " : "FAIL "); fails += !ok_; printf(__VA_ARGS__); \
	if (!ok_ && e_) printf(": %s", strerror(e_)); printf("\n"); } while (0)

#define MAP_SIZE (1 << 20)

static int binder_open(const char *path, void **map)
{
	int fd = open(path, O_RDWR | O_CLOEXEC);
	if (fd < 0)
		return -1;
	*map = mmap(NULL, MAP_SIZE, PROT_READ, MAP_PRIVATE, fd, 0);
	return *map == MAP_FAILED ? -1 : fd;
}

static int binder_write_read(int fd, void *wbuf, size_t wlen, void *rbuf, size_t rlen, size_t *rconsumed)
{
	struct binder_write_read bwr = {
		.write_size = wlen, .write_buffer = (uintptr_t)wbuf,
		.read_size = rlen, .read_buffer = (uintptr_t)rbuf,
	};
	int r = ioctl(fd, BINDER_WRITE_READ, &bwr);
	if (rconsumed)
		*rconsumed = bwr.read_consumed;
	return r;
}

// Scans the read buffer for cmd; returns a pointer to its payload or NULL.
static void *find_cmd(uint8_t *buf, size_t len, uint32_t cmd)
{
	size_t off = 0;
	while (off + 4 <= len) {
		uint32_t c = *(uint32_t *)(buf + off);
		off += 4;
		if (c == cmd)
			return buf + off;
		off += _IOC_SIZE(c);
	}
	return NULL;
}

static void test_binder(void)
{
	const char *dir = "/dev/binderfs";
	mkdir(dir, 0755);
	CHECK(mount("binder", dir, "binder", 0, NULL) == 0 || errno == EBUSY, "mount binderfs on %s", dir);
	struct stat st;
	CHECK(stat("/dev/binderfs/binder-control", &st) == 0, "binder-control exists");
	const char *dev = "/dev/binderfs/binder";
	if (stat(dev, &st) != 0) {
		// No default devices: make one through binder-control.
		int ctl = open("/dev/binderfs/binder-control", O_RDWR);
		struct binderfs_device d = { .name = "smoke" };
		CHECK(ctl >= 0 && ioctl(ctl, BINDER_CTL_ADD, &d) == 0, "BINDER_CTL_ADD smoke");
		dev = "/dev/binderfs/smoke";
	} else {
		printf("ok   default device %s exists\n", dev);
	}

	void *map;
	int fd = binder_open(dev, &map);
	CHECK(fd >= 0, "open + mmap %s", dev);
	if (fd < 0)
		return;
	struct binder_version ver;
	CHECK(ioctl(fd, BINDER_VERSION, &ver) == 0 && ver.protocol_version == BINDER_CURRENT_PROTOCOL_VERSION,
	      "BINDER_VERSION %d", ver.protocol_version);
	CHECK(ioctl(fd, BINDER_SET_CONTEXT_MGR, 0) == 0, "BINDER_SET_CONTEXT_MGR");

	pid_t pid = fork();
	if (pid == 0) {
		// Client: a transaction to handle 0 with a payload, wait for the reply.
		close(fd);
		void *cmap;
		int cfd = binder_open(dev, &cmap);
		const char msg[] = "hello from the client";
		struct {
			uint32_t cmd;
			struct binder_transaction_data tr;
		} __attribute__((packed)) w = { BC_TRANSACTION, {
			.target.handle = 0, .code = 42,
			.data_size = sizeof(msg), .data.ptr.buffer = (uintptr_t)msg,
		} };
		uint8_t rbuf[512];
		size_t got;
		if (binder_write_read(cfd, &w, sizeof(w), rbuf, sizeof(rbuf), &got) < 0)
			_exit(2);
		struct binder_transaction_data *reply = find_cmd(rbuf, got, BR_REPLY);
		while (!reply) {
			if (binder_write_read(cfd, NULL, 0, rbuf, sizeof(rbuf), &got) < 0)
				_exit(3);
			reply = find_cmd(rbuf, got, BR_REPLY);
		}
		const char *data = (const char *)(uintptr_t)reply->data.ptr.buffer;
		_exit(strcmp(data, "reply from the context manager") == 0 ? 0 : 4);
	}

	// Context manager: receive the transaction (data lands in our binder
	// mapping, put there by vm_insert_page'd pages), check it, reply.
	uint8_t rbuf[512];
	size_t got;
	uint32_t enter = BC_ENTER_LOOPER;
	binder_write_read(fd, &enter, sizeof(enter), NULL, 0, NULL);
	struct binder_transaction_data *tr = NULL;
	for (int i = 0; i < 10 && !tr; i++) {
		if (binder_write_read(fd, NULL, 0, rbuf, sizeof(rbuf), &got) < 0)
			break;
		tr = find_cmd(rbuf, got, BR_TRANSACTION);
	}
	const char *data = tr ? (const char *)(uintptr_t)tr->data.ptr.buffer : "";
	int in_map = tr && (uintptr_t)data >= (uintptr_t)map && (uintptr_t)data < (uintptr_t)map + MAP_SIZE;
	CHECK(tr && tr->code == 42 && in_map && strcmp(data, "hello from the client") == 0,
	      "BR_TRANSACTION received in the mmap'd buffer (\"%s\")", data);

	const char rmsg[] = "reply from the context manager";
	struct {
		uint32_t free_cmd;
		binder_uintptr_t free_ptr;
		uint32_t cmd;
		struct binder_transaction_data tr;
	} __attribute__((packed)) w = { BC_FREE_BUFFER, tr ? tr->data.ptr.buffer : 0, BC_REPLY, {
		.data_size = sizeof(rmsg), .data.ptr.buffer = (uintptr_t)rmsg,
	} };
	CHECK(binder_write_read(fd, &w, sizeof(w), NULL, 0, NULL) == 0, "BC_REPLY");
	int status;
	waitpid(pid, &status, 0);
	CHECK(WIFEXITED(status) && WEXITSTATUS(status) == 0, "client got the reply (status %d)", WEXITSTATUS(status));
	close(fd);
}

static long bpf(int cmd, union bpf_attr *attr)
{
	return syscall(SYS_bpf, cmd, attr, sizeof(*attr));
}

static void test_bpf(void)
{
	union bpf_attr a = { .map_type = BPF_MAP_TYPE_ARRAY, .key_size = 4, .value_size = 8, .max_entries = 4 };
	int map = bpf(BPF_MAP_CREATE, &a);
	CHECK(map >= 0, "BPF_MAP_CREATE array");
	if (map < 0)
		return;
	uint32_t key = 1;
	uint64_t val = 0x1234, out = 0;
	memset(&a, 0, sizeof(a));
	a.map_fd = map, a.key = (uintptr_t)&key, a.value = (uintptr_t)&val;
	CHECK(bpf(BPF_MAP_UPDATE_ELEM, &a) == 0, "BPF_MAP_UPDATE_ELEM");
	a.value = (uintptr_t)&out;
	CHECK(bpf(BPF_MAP_LOOKUP_ELEM, &a) == 0 && out == 0x1234, "BPF_MAP_LOOKUP_ELEM");

	// Socket filter: r0 = map[1] (0x1234 -> accept), via a helper call,
	// which runs on the BPF interpreter.
	struct bpf_insn prog[] = {
		{ .code = BPF_ST | BPF_MEM | BPF_W, .dst_reg = 10, .off = -4, .imm = 1 },  // *(u32 *)(fp-4) = 1
		{ .code = BPF_LD | BPF_DW | BPF_IMM, .dst_reg = 1, .src_reg = BPF_PSEUDO_MAP_FD, .imm = map },
		{ 0 },
		{ .code = BPF_ALU64 | BPF_MOV | BPF_X, .dst_reg = 2, .src_reg = 10 },
		{ .code = BPF_ALU64 | BPF_ADD | BPF_K, .dst_reg = 2, .imm = -4 },
		{ .code = BPF_JMP | BPF_CALL, .imm = BPF_FUNC_map_lookup_elem },
		{ .code = BPF_JMP | BPF_JEQ | BPF_K, .dst_reg = 0, .off = 2, .imm = 0 },
		{ .code = BPF_LDX | BPF_MEM | BPF_DW, .dst_reg = 0, .src_reg = 0 },
		{ .code = BPF_JMP | BPF_EXIT },
		{ .code = BPF_ALU64 | BPF_MOV | BPF_K, .dst_reg = 0, .imm = 0 },
		{ .code = BPF_JMP | BPF_EXIT },
	};
	char log[4096] = "";
	memset(&a, 0, sizeof(a));
	a.prog_type = BPF_PROG_TYPE_SOCKET_FILTER;
	a.insns = (uintptr_t)prog, a.insn_cnt = sizeof(prog) / sizeof(prog[0]);
	a.license = (uintptr_t)"GPL";
	a.log_buf = (uintptr_t)log, a.log_size = sizeof(log), a.log_level = 1;
	int pfd = bpf(BPF_PROG_LOAD, &a);
	CHECK(pfd >= 0, "BPF_PROG_LOAD socket filter (verifier)");
	if (pfd < 0) {
		printf("%s\n", log);
		return;
	}
	int sv[2];
	socketpair(AF_UNIX, SOCK_DGRAM, 0, sv);
	CHECK(setsockopt(sv[1], SOL_SOCKET, SO_ATTACH_BPF, &pfd, sizeof(pfd)) == 0, "SO_ATTACH_BPF");
	char buf[8];
	write(sv[0], "ping", 4);
	CHECK(recv(sv[1], buf, sizeof(buf), MSG_DONTWAIT) == 4, "packet passes the filter");

	// BPF_PROG_TEST_RUN-free check that the program decides: map[1] = 0
	// makes it drop.
	val = 0;
	memset(&a, 0, sizeof(a));
	a.map_fd = map, a.key = (uintptr_t)&key, a.value = (uintptr_t)&val;
	bpf(BPF_MAP_UPDATE_ELEM, &a);
	write(sv[0], "ping", 4);
	errno = 0;
	CHECK(recv(sv[1], buf, sizeof(buf), MSG_DONTWAIT) < 0 && errno == EAGAIN, "packet dropped once map[1] = 0");
}

static void test_selinux(void)
{
	// selinuxfs is registered only when SELinux was initialized at boot.
	char fs[4096] = "";
	int fd = open("/proc/filesystems", O_RDONLY);
	if (fd >= 0) {
		ssize_t n = read(fd, fs, sizeof(fs) - 1);
		fs[n > 0 ? n : 0] = 0;
		close(fd);
	}
	if (!strstr(fs, "selinuxfs")) {
		printf("info SELinux not active (boot with lsm=selinux to test it)\n");
		return;
	}
	printf("info SELinux active\n");
	mkdir("/sys/fs/selinux", 0755);
	CHECK(mount("selinuxfs", "/sys/fs/selinux", "selinuxfs", 0, NULL) == 0 || errno == EBUSY, "mount selinuxfs");
	char enforce[4] = "?";
	fd = open("/sys/fs/selinux/enforce", O_RDONLY);
	CHECK(fd >= 0 && read(fd, enforce, 1) == 1, "read /sys/fs/selinux/enforce (%s)", enforce);
	struct stat st;
	CHECK(stat("/sys/fs/selinux/load", &st) == 0, "/sys/fs/selinux/load exists (policy can be loaded)");
}

int main(void)
{
	printf("== binder\n");
	test_binder();
	printf("== bpf\n");
	test_bpf();
	printf("== selinux\n");
	test_selinux();
	printf("android-smoke: %s (%d failed)\n", fails ? "FAIL" : "PASS", fails);
	return fails != 0;
}
