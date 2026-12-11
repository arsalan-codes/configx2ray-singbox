# DoomVpn workspace tasks.
#
# Prerequisites: a Linux host (or WSL2) with Rust, a C toolchain, and — for the
# privileged lab in M1 — root, iproute2, nftables and tc. `make doctor` reports
# what is missing.

CARGO ?= cargo
EVIDENCE := target/evidence

.PHONY: build test doctor selftest verify fmt fmt-check clippy clean evidence

build:
	$(CARGO) build --workspace --all-targets

test:
	$(CARGO) test --workspace

fmt:
	$(CARGO) fmt --all

fmt-check:
	$(CARGO) fmt --all -- --check

clippy:
	$(CARGO) clippy --workspace --all-targets -- -D warnings

doctor:
	@mkdir -p $(EVIDENCE)
	$(CARGO) run --quiet -p doomvpn-cli -- doctor | tee $(EVIDENCE)/doctor.txt

selftest:
	@mkdir -p $(EVIDENCE)
	$(CARGO) run --quiet -p doomvpn-cli -- selftest | tee $(EVIDENCE)/selftest.txt

demo:
	@mkdir -p $(EVIDENCE)
	$(CARGO) run --quiet -p doomvpn-cli -- demo | tee $(EVIDENCE)/datapath-demo.txt

# Privileged Linux lab (requires root in the current environment).
# Use: sudo make lab-up   (or run `sudo bash lab/netns.sh up`)
lab-up:
	bash lab/netns.sh up

lab-verify:
	bash lab/netns.sh verify

lab-down:
	bash lab/netns.sh down

# The gate used before committing or handing off.
verify: fmt-check clippy test selftest

clean:
	$(CARGO) clean

# Copies the latest machine evidence into the tracked evidence directory.
evidence:
	@mkdir -p docs/evidence
	cp $(EVIDENCE)/doctor.txt docs/evidence/doctor-linux.txt 2>/dev/null || true
	cp $(EVIDENCE)/selftest.txt docs/evidence/selftest-linux.txt 2>/dev/null || true
	@echo "evidence copied from $(EVIDENCE) to docs/evidence"
