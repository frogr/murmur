# Murmur build entry points. Requires only Swift Command Line Tools (no Xcode).

PACKAGES := Packages/MurmurCore Packages/CaptureKit Packages/TranscribeKit \
	Packages/InsertKit Packages/RefineKit Packages/ClipKit Packages/LlamaEngine
APP_PKG  := Apps/MurmurMac

# Work around broken CLT SwiftPM installs (see scripts/clt-fix.sh). Both are
# empty on healthy machines, in which case no env var/flag is applied.
SWIFTPM_FIX := $(shell ./scripts/clt-fix.sh libs-dir)
ifneq ($(SWIFTPM_FIX),)
export SWIFTPM_CUSTOM_LIBS_DIR := $(SWIFTPM_FIX)
endif
CLT_VFS := $(shell ./scripts/clt-fix.sh vfsoverlay)
ifneq ($(CLT_VFS),)
# -Xswiftc covers target compiles; -Xbuild-tools-swiftc covers manifest and
# plugin compiles (dependency manifests import Foundation too).
SWIFT_FLAGS := -Xswiftc -vfsoverlay -Xswiftc $(CLT_VFS) \
	-Xbuild-tools-swiftc -vfsoverlay -Xbuild-tools-swiftc $(CLT_VFS)
endif

.PHONY: build debug test run clean deps setup-signing dmg

## One-time: create a stable signing identity so Accessibility/mic grants
## survive rebuilds (otherwise ad-hoc signing breaks them every build).
setup-signing:
	./scripts/setup-signing.sh

## Fetch binary dependencies (llama.cpp xcframework); no-op when present
deps:
	./scripts/fetch-llama.sh

## Build the release .app bundle at build/Murmur.app
build: deps
	swift build --package-path $(APP_PKG) -c release $(SWIFT_FLAGS)
	./scripts/bundle.sh release

## Build a debug .app bundle
debug: deps
	swift build --package-path $(APP_PKG) -c debug $(SWIFT_FLAGS)
	./scripts/bundle.sh debug

## Run unit tests for every package that has them
test: deps
	@for pkg in $(PACKAGES); do \
		echo "==> swift test ($$pkg)"; \
		swift test --package-path $$pkg $(SWIFT_FLAGS) || exit 1; \
	done

## Package the built .app into a distributable build/Murmur.dmg.
## Set DEVID_APP + NOTARY_PROFILE for a signed, notarized image (see
## docs/DISTRIBUTION.md).
dmg: build
	./scripts/make-dmg.sh

## Build and launch the app
run: build
	open build/Murmur.app

clean:
	rm -rf build
	swift package --package-path $(APP_PKG) clean 2>/dev/null || true
	@for pkg in $(PACKAGES); do \
		swift package --package-path $$pkg clean 2>/dev/null || true; \
	done
