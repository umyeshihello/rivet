ASFLAGS = --64 -g
rivet: src/main.s src/*.s help.txt
tests/rootfs/probe: tests/probe.s src/abi.s
tests/check: tests/check.s src/abi.s
rivet tests/check tests/rootfs/probe:
	mkdir -p $(@D)
	as $(ASFLAGS) -o $(@F).o $<
	ld -static -z noexecstack -o $@ $(@F).o
.PHONY: clean check integration
clean:
	rm -f rivet tests/rootfs/probe tests/check rivet.o check.o probe.o
check integration: rivet tests/rootfs/probe tests/check
	./tests/check
