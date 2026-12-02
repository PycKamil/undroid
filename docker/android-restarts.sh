#!/bin/sh
# Guest: what makes init restart zygote (services dying, onrestart actions).
dmesg | sed 's/^\[[ 0-9.]*\] //' | grep -E "init: (Service '[^']*' \(pid [0-9]+\) (received signal|exited with status)|Command 'restart[^']*'|starting service '(zygote|netd|statsd|servicemanager|system_server)')" \
	| grep -vE "exec [0-9]+ |oneshot|boringssl|apexd|qemu|linkerconfig|bpfloader|derive_|odsign|update_verifier|ranchu-setup|took [0-9]+ms and failed: service" \
	| awk 'NR>=('${SKIP:-0}')' | head -${M:-60} | cut -c1-180
