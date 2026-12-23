.PHONY: dev python lock pmd3-check pmd3-update python-rollback app release run install clean check check-static icon test

# The bundle macOS shows is PhoneDeck.app; executable, bundle id, logs and settings keep the PMD3Bar name.
APP_NAME := PhoneDeck
APP_DIR := $(HOME)/Applications
LSREGISTER := /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

# Run from source, using $PMD3_PYTHON or ~/miniforge3/envs/pymobiledevice as the Python.
dev:
	swift run PMD3Bar

# Download the pinned CPython and install pymobiledevice3 into build/python.
python:
	./scripts/fetch-python.sh

# Pin pymobiledevice3 $(PMD3_VERSION) and all its dependencies, with hashes, in scripts/pymobiledevice3.lock.
# Other pins stay as they are unless the new version needs others; UPGRADE_ALL=1 refreshes them all.
lock:
	@test -n "$(PMD3_VERSION)" || { echo "Usage: PMD3_VERSION=<version> make lock"; exit 1; }
	./scripts/lock-python.sh "$(PMD3_VERSION)"

# Is a new pymobiledevice3 compatible? Release notes and upstream diff crossed with what the app uses
# (scripts/check.py). Changes nothing. Latest on PyPI, or PMD3_VERSION=<version>. Exit 0 = compatible.
pmd3-check:
	@CHECK_ONLY=1 ./scripts/update-pmd3.sh

# pmd3-check, then if compatible: lock, install behind check.py, tests, app, RUNBOOK, commit. Undoes itself on failure.
# ACCEPT=1 goes on after a "review by hand" verdict; CHECK_DEVICE=1 adds the iPhone checks; INSTALL=1 installs.
pmd3-update:
	@./scripts/update-pmd3.sh

# Put back the runtime that the last `make python` replaced (build/python.prev), and vice versa.
python-rollback:
	@test -d build/python.prev || { echo "No previous version in build/python.prev"; exit 1; }
	mv build/python build/python.swap && mv build/python.prev build/python && mv build/python.swap build/python.prev
	@build/python/bin/python3 -I -m pymobiledevice3 version
	@echo "Restored. Now 'make install' to update the app."

# Build build/$(APP_NAME).app (needs `make python` once).
app:
	./scripts/build-app.sh

# Developer ID signature + notarization, packed as build/$(APP_NAME)-<version>.zip (see RUNBOOK).
# NOTARIZE=0 signs only; SIGN_IDENTITY / NOTARY_PROFILE pick the identity and the notarytool credentials.
release:
	./scripts/release.sh

run: app
	open build/$(APP_NAME).app

# Unit tests of the pure logic in Sources/PMD3BarCore (no iPhone needed).
test:
	swift run -c release --arch arm64 PMD3BarCoreTests

# Verify the embedded pymobiledevice3 still provides what PhoneDeck uses (see RUNBOOK).
# With an iPhone connected it also tests it; CHECK_ARGS="--location" tests the simulated location too.
check:
	build/python/bin/python3 -I scripts/check.py $(CHECK_ARGS)

check-static:
	build/python/bin/python3 -I scripts/check.py --no-device

# Rebuild Resources/AppIcon.icns from Resources/AppIcon-source.png (see scripts/make-icon.py).
icon:
	build/python/bin/python3 -I scripts/make-icon.py

# Copy the app to ~/Applications. Also removes PMD3Bar.app, the same app under its former name.
install: app
	-pkill -INT -f "$(APP_DIR)/$(APP_NAME).app/Contents/MacOS/PMD3Bar"
	-pkill -INT -f "$(APP_DIR)/$(APP_NAME).app/Contents/Resources/python/bin/python3"
	-pkill -INT -f "$(APP_DIR)/PMD3Bar.app/Contents/MacOS/PMD3Bar"
	-pkill -INT -f "$(APP_DIR)/PMD3Bar.app/Contents/Resources/python/bin/python3"
	mkdir -p "$(APP_DIR)"
	@if [ -d "$(APP_DIR)/PMD3Bar.app" ]; then \
		$(LSREGISTER) -u "$(APP_DIR)/PMD3Bar.app" 2>/dev/null; \
		/bin/rm -rf "$(APP_DIR)/PMD3Bar.app"; \
		echo "Removed the old $(APP_DIR)/PMD3Bar.app"; \
	fi
	/bin/rm -rf "$(APP_DIR)/$(APP_NAME).app"
	cp -a build/$(APP_NAME).app "$(APP_DIR)/$(APP_NAME).app"
	-$(LSREGISTER) -f "$(APP_DIR)/$(APP_NAME).app"
	@echo "Installed in ~/Applications/$(APP_NAME).app"

clean:
	/bin/rm -rf build/$(APP_NAME).app build/PMD3Bar.app .build
