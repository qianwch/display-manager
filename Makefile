APP := 显示器切换.app
BINARY := $(APP)/Contents/MacOS/DisplayManager
FLAGS := -target arm64-apple-macos13.0 -O -warnings-as-errors

.DELETE_ON_ERROR:
.PHONY: all test status
all: $(BINARY)

$(BINARY): $(wildcard Sources/*.swift) Sources/LidMessage.h Info.plist Makefile scripts/build-app.sh scripts/fetch-sparkle.sh
	scripts/build-app.sh "$(APP)"

test:
	@set -eu; base="$$HOME/devel/codex-work"; mkdir -p "$$base"; \
	tmp=$$(mktemp -d "$$base/display-manager-tests.XXXXXX"); \
	trap 'rm -rf "$$tmp"' EXIT; \
	xcrun swiftc $(FLAGS) Sources/DisplayController.swift Sources/DisplayLayout.swift Sources/SystemDisplays.swift Tests/*.swift -o "$$tmp/check"; \
	"$$tmp/check"

status: $(BINARY)
	@"$(BINARY)" --status
