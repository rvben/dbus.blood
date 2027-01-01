# Every check runs locally with the same command as in CI.
BLOOD ?= blood
# How long `make fuzz` spends on each test.
FUZZ ?= 30s

.PHONY: check pure lint test fuzz bus example installed

check: export BLOOD_NO_VERDICT_CACHE := 1
check: pure lint test

.PHONY: test-cached
test-cached: export BLOOD_DB = $(TEST_DB)
test-cached:
	@case "$$BLOOD_DB" in /*) ;; *) echo "set TEST_DB to an absolute path for this checkout" >&2; exit 2;; esac
	$(MAKE) test

# `dbus` itself has no I/O, clock, randomness or native code.
pure:
	./scripts/check-pure.sh

# This covers every package of the workspace, like `test`.
lint:
	$(BLOOD) check .
	$(BLOOD) lint .

test:
	$(BLOOD) test .

# Hostile bytes for everything that reads what a bus sends.
fuzz:
	$(BLOOD) test . -k trap --fuzz $(FUZZ)

# Has the D-Bus tools of GLib and systemd use an object of ours, on a message bus that is started for
# it. Needs Linux.
bus:
	mkdir -p .build
	cd check && $(BLOOD) build check.main -o ../.build/check --dev
	./check/bus.sh .build/check

# Lists who is on your session bus. Needs Linux.
example:
	mkdir -p .build
	cd example && $(BLOOD) build example.main -o ../.build/example --dev
	.build/example

# Uses the published version, with the commands of the README. Run it after a release, on Linux.
installed:
	./scripts/installed.sh $(BLOOD) ".Clock, .Env, .Net, .Stdio"

# Exercise the selected compiler even when the workspace pins a different version.
.PHONY: compat
compat: export BLOOD_TOOLCHAIN := local
compat: export BLOOD_NO_VERDICT_CACHE := 1
compat:
	$(BLOOD) --version
	$(MAKE) -j1 check
	dbus-run-session -- $(MAKE) -j1 example
