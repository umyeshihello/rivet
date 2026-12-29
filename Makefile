ASFLAGS = --64 -g
rivet: src/main.s src/*.s help.txt
tests/rootfs/probe: tests/probe.s src/abi.s
tests/check: tests/check.s src/abi.s
rivet tests/check tests/rootfs/probe:
	mkdir -p $(@D)
	as $(ASFLAGS) -o $(@F).o $<
	ld -static -z noexecstack -o $@ $(@F).o
# Fixture: gzip, a hard link, and a file whose path needs a long-name record.
LAYER = tests/layer/$(shell printf 'directory-%.0s' 1 2 3 4 5 6 7 8 9 10 11 12)
tests/layer.tar.gz: tests/rootfs/probe
	mkdir -p $(LAYER)
	cp $< $(LAYER)/probe
	ln -f $(LAYER)/probe tests/layer/hard
	ln -sfn $(notdir $(LAYER)) tests/layer/deep
	ln -sf probe $(LAYER)/link
	tar -czf $@ -C tests/layer .
# Download an official root filesystem and load it as a local image.
ALPINE = https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/x86_64
DEBIAN = https://raw.githubusercontent.com/debuerreotype/docker-debian-artifacts/dist-amd64/stable/slim/oci/blobs/rootfs.tar.gz
alpine: rivet
	set -e; file=$$(curl -fsSL $(ALPINE)/latest-releases.yaml | awk '/file: alpine-minirootfs/ {print $$2}'); \
	curl -fsSL $(ALPINE)/$$file | ./rivet load alpine /bin/sh
debian: rivet
	curl -fsSL $(DEBIAN) | ./rivet load debian /bin/bash
.PHONY: clean check integration alpine debian
clean:
	rm -f rivet tests/rootfs/probe tests/check rivet.o check.o probe.o
check integration: rivet tests/rootfs/probe tests/check tests/layer.tar.gz
	./tests/check
