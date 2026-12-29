SIMPLEC := .toolchain/simple/simplec

PREFIX ?= $(HOME)/.local

.PHONY: all toolchain test install clean
all: build/agentNet

toolchain:
	@sh tools/toolchain.sh

build/gen/profiles.simp: $(wildcard profiles/*.sb) $(wildcard boss/*.md) tools/embed_profiles.sh
	@sh tools/embed_profiles.sh

build/agentNet: $(wildcard src/*.simp) build/gen/profiles.simp toolchain/simple.ref | toolchain
	@mkdir -p build
	$(SIMPLEC) src/main.simp --link sqlite3 -o build/agentNet

test: build/agentNet
	@sh tests/run.sh
	@sh tests/unit/run.sh
	@sh tests/scenarios/run.sh
	@sh tests/regressions/run.sh
	@sh tests/team/run.sh
	@sh tests/privacy/run.sh

# Copy to a new file and rename it over the old one: copying straight over
# a binary that has run keeps its inode, and macOS then kills the new
# contents for not matching the code signature it cached.
install: build/agentNet
	mkdir -p "$(PREFIX)/bin"
	cp build/agentNet "$(PREFIX)/bin/.agentNet.new"
	mv -f "$(PREFIX)/bin/.agentNet.new" "$(PREFIX)/bin/agentNet"

clean:
	rm -rf build
