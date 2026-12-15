# =============================================================================
# AETHER: Autonomous FPGA Computing Platform - Top-Level Build & Verification
# =============================================================================
# Toolchain paths (auto-detects ~/tools/oss-cad-suite if installed)
OSS_CAD_BIN ?= $(HOME)/tools/oss-cad-suite/bin
OSS_PY3_BIN ?= $(HOME)/tools/oss-cad-suite/py3bin
export PATH := $(OSS_PY3_BIN):$(OSS_CAD_BIN):$(HOME)/tools/sv2v/sv2v-macOS:$(HOME)/.cargo/bin:$(HOME)/.local/bin:$(PATH)

PYTHON      ?= $(shell $(OSS_CAD_BIN)/cocotb-config --python-bin 2>/dev/null || command -v python3)
SLANG       ?= $(OSS_CAD_BIN)/slang
VERILATOR   ?= $(OSS_CAD_BIN)/verilator
YOSYS       ?= $(OSS_CAD_BIN)/yosys
SBY         ?= $(OSS_CAD_BIN)/sby
CXX         ?= clang++
CXXFLAGS    ?= -std=c++23 -O2 -Wall -Wextra

ROOT_DIR    := $(CURDIR)
RTL_COMMON  := rtl/common/aether_pkg.sv \
               rtl/common/aether_skid_buf.sv \
               rtl/common/aether_sync_fifo.sv \
               rtl/common/aether_cdc_fifo.sv \
               rtl/common/aether_qos_arbiter.sv \
               rtl/common/aether_credit_link.sv

.PHONY: all help info models lint test formal synth sw demos clean

all: models lint test formal sw

help:
	@echo "AETHER Autonomous FPGA Computing Platform - Make Targets"
	@echo "  make info      - Print verified local EDA/SW toolchain versions"
	@echo "  make models    - Build & run C++23 analytical performance models (Level 1)"
	@echo "  make lint      - Run Slang SV-2023 + Verilator lint across all RTL"
	@echo "  make test      - Run cocotb + Verilator unit/subsystem/SoC tests (Level 3)"
	@echo "  make formal    - Run SymbiYosys + Z3 formal proofs"
	@echo "  make synth     - Run Yosys Xilinx UltraScale+ (xcup) synthesis (Level 4)"
	@echo "  make sw        - Build & test C++23 runtime and Rust hypervisor control plane"
	@echo "  make demos     - Run flagship end-to-end demonstrations A-G"
	@echo "  make clean     - Remove temporary build artifacts"

info:
	@echo "Verilator : $$($(VERILATOR) --version)"
	@echo "Yosys     : $$($(YOSYS) -V)"
	@echo "Slang     : $$($(SLANG) --version)"
	@echo "Z3        : $$(z3 --version)"
	@echo "cocotb    : $$(cocotb-config --version) (python: $(PYTHON))"
	@echo "Rust      : $$(rustc --version)"
	@echo "C++       : $$($(CXX) --version | head -n1)"

models:
	@mkdir -p build/models results/models
	$(CXX) $(CXXFLAGS) benchmarks/models/aether_perf_model.cpp -o build/models/aether_perf_model
	./build/models/aether_perf_model --json results/models/analytical_ceilings.json

lint:
	@echo "[lint] Running Slang static elaboration & lint..."
	$(SLANG) --lint-only -I rtl/common $(shell find rtl accelerators boards/v80 -name '*.sv' | sort)
	@echo "[lint] Slang passed with 0 errors."

test:
	@mkdir -p results/sim
	$(PYTHON) -m pytest -v verification/

demos:
	@mkdir -p results/sim
	$(PYTHON) -m pytest -v demonstrations/

formal:
	@mkdir -p results/formal
	$(PYTHON) formal/run_formal.py

synth:
	@mkdir -p results/synth
	$(PYTHON) synthesis/scripts/synth_xcup.py --all

sw:
	@echo "[sw] Building & testing C++23 runtime..."
	@mkdir -p build/sw
	$(CXX) $(CXXFLAGS) -I software/runtime/cpp software/runtime/cpp/aether_runtime_test.cpp -o build/sw/aether_runtime_test
	./build/sw/aether_runtime_test
	@echo "[sw] Building & testing Rust hypervisor control plane..."
	cd software/runtime/rust && cargo test

clean:
	rm -rf build sim_build obj_dir .pytest_cache synthesis/work
