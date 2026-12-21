SIMPLEC := .toolchain/simple/simplec

PREFIX ?= $(HOME)/.local

.PHONY: all toolchain test install clean
all: build/agentNet

toolchain:
	@sh tools/toolchain.sh

build/agentNet: $(wildcard src/*.simp) toolchain/simple.ref | toolchain
	@mkdir -p build
	$(SIMPLEC) src/main.simp --link sqlite3 -o build/agentNet

test: build/agentNet
	@sh tests/run.sh
	@sh tests/unit/run.sh
	@sh tests/privacy/run.sh

install: build/agentNet
	mkdir -p $(PREFIX)/bin
	cp build/agentNet $(PREFIX)/bin/agentNet

clean:
	rm -rf build
