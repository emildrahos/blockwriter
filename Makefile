SHELL       := /bin/bash
.SHELLFLAGS := -o pipefail -c

PROJECT   := Blockwriter.xcodeproj
SCHEME    := Blockwriter
DERIVED   := build/DerivedData
APP       := $(DERIVED)/Build/Products/Debug/Blockwriter.app
XCB       := xcodebuild -project $(PROJECT) -scheme $(SCHEME) -destination 'platform=macOS' -derivedDataPath $(DERIVED)

.PHONY: gen build test core-test run clean

gen:
	xcodegen generate --quiet

build: gen
	$(XCB) -quiet build

# All tests: WritingCore package tests + app tests, through xcodebuild.
test: gen
	$(XCB) test 2>&1 | grep -E "error:|recorded an issue|Test run with|Suite .* failed|TEST (SUCCEEDED|FAILED)"

# Fast loop for the pure model only.
core-test:
	cd Packages/WritingCore && swift test

run: build
	@pkill -x Blockwriter && sleep 1 || true
	open $(APP)

clean:
	rm -rf build $(PROJECT)
