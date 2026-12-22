SHELL       := /bin/bash
.SHELLFLAGS := -o pipefail -c

PROJECT   := Blockwriter.xcodeproj
SCHEME    := Blockwriter
DERIVED   := build/DerivedData
APP       := $(DERIVED)/Build/Products/Debug/Blockwriter.app
# Build number = number of commits; the commit (+ "-modified" with uncommitted changes)
# shows in About Blockwriter, so every build can be traced back.
BUILD_NUMBER := $(shell git rev-list --count HEAD)
COMMIT    := $(shell git rev-parse --short HEAD)$(shell git diff --quiet HEAD || echo -modified)
VERSION   := $(shell sed -n 's/^ *MARKETING_VERSION: "\(.*\)"/\1/p' project.yml)
XCB       := xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination 'platform=macOS' -derivedDataPath $(DERIVED) \
             CURRENT_PROJECT_VERSION=$(BUILD_NUMBER) BLOCKWRITER_COMMIT=$(COMMIT)

.PHONY: gen build test core-test run release clean

gen:
	xcodegen generate --quiet

# The `touch`: incremental builds keep the app folder's old date, and macOS then goes on
# showing icons it cached for an earlier build.
build: gen
	$(XCB) -quiet build
	touch $(APP)

# All tests: WritingCore package tests + app tests, through xcodebuild.
test: gen
	$(XCB) test 2>&1 | grep -E "error:|recorded an issue|Test run with|Suite .* failed|TEST (SUCCEEDED|FAILED)"

# Fast loop for the pure model only.
core-test:
	cd Packages/WritingCore && swift test
	cd Packages/AILink && swift test

run: build
	@pkill -x Blockwriter && sleep 1 || true
	open $(APP)

# Release build for another Mac: Apple silicon (macOS 27 is arm64-only), ad-hoc signed,
# zipped to build/Blockwriter.zip. Not notarized: confirm on first open (see CLAUDE.md).
RELEASE_APP := $(DERIVED)/Build/Products/Release/Blockwriter.app
# Stripping removes debug entries, which hold folder paths of the Mac that built it.
release: gen
	$(XCB) -quiet -configuration Release ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
		DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES STRIP_STYLE=debugging build
	touch $(RELEASE_APP)
	codesign --verify --deep --strict $(RELEASE_APP)
	rm -f build/Blockwriter*.zip
	ditto -c -k --keepParent $(RELEASE_APP) build/Blockwriter-$(VERSION)-$(BUILD_NUMBER).zip
	@echo "→ build/Blockwriter-$(VERSION)-$(BUILD_NUMBER).zip (version $(VERSION), build $(BUILD_NUMBER), $(COMMIT))"

clean:
	rm -rf build $(PROJECT)
