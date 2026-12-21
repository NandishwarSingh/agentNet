SIMPLEC := .toolchain/simple/simplec

.PHONY: all toolchain test clean
all: build/agentNet

toolchain:
	@sh tools/toolchain.sh

build/agentNet: $(wildcard src/*.simp) toolchain/simple.ref | toolchain
	@mkdir -p build
	$(SIMPLEC) src/main.simp -o build/agentNet

test: build/agentNet
	@sh tests/run.sh
	@sh tests/privacy/run.sh

clean:
	rm -rf build
