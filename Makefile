# The Antresol app for iPhone and iPad. Needs the server's repository beside this
# one (ANTRESOL: the book reader's bundle and the fixture server).
ANTRESOL ?= ../antresol
READER_OUT := VaultKit/Sources/VaultReaderWeb/Resources/reader

# One app (Debug and Release, scheme Vault). The bundle
# id and the name default to project.yml's; Local.xcconfig (copied
# from Local.xcconfig.example by apple-gen) may override them.
VAULT_BUNDLE_ID ?= $(or $(shell sed -n 's/^VAULT_BUNDLE_ID *= *//p' Local.xcconfig 2>/dev/null),$(shell sed -n 's/^ *VAULT_BUNDLE_ID: *//p' project.yml))
# The .app and executable name (VAULT_PRODUCT_NAME = VAULT_DISPLAY_NAME).
VAULT_APP_NAME ?= $(or $(shell sed -n 's/^VAULT_DISPLAY_NAME *= *//p' Local.xcconfig 2>/dev/null),$(shell sed -n 's/^ *VAULT_DISPLAY_NAME: *//p' project.yml))
APPLE_DD ?= .build/dd
APPLE_PROJECT := -project Vault.xcodeproj -scheme Vault -derivedDataPath $(APPLE_DD)
VAULT_FIXTURE_URL ?=
SCREENS ?= address profiles password
DEVICE ?=

.PHONY: apple-reader apple-gen apple-test apple-fixtures apple-snapshots apple-ios-check \
	apple-sim-test apple-layout-test apple-ui-test apple-shots-sim apple-device apple-device-test

# The reader bundle (web/src/reader/native, built by Vite into
# VaultReaderWeb/Resources/reader; generated, not committed).
apple-reader:
	@# the public config writes into $(ANTRESOL)/apple/...: build there, move it here
	npm --prefix $(ANTRESOL)/web run build:reader-native
	find $(READER_OUT) -mindepth 1 ! -name .keep -exec rm -rf {} +
	cp -R $(ANTRESOL)/apple/$(READER_OUT)/. $(READER_OUT)/ && rm -rf $(ANTRESOL)/apple

apple-gen: apple-reader
	@[ -f Local.xcconfig ] || cp Local.xcconfig.example Local.xcconfig
	xcodegen generate --quiet

apple-test: apple-reader
	swift test --package-path VaultKit

apple-fixtures:
	scripts/capture-fixtures.sh

apple-snapshots: apple-reader
	SNAPSHOTS=1 swift test --package-path VaultKit --filter Snapshot

apple-ios-check: apple-gen
	xcodebuild $(APPLE_PROJECT) -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
	xcodebuild $(APPLE_PROJECT) -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build

apple-sim-test: apple-gen
	@if xcrun simctl list devices available | grep -q "Vault iPhone ("; then \
		xcodebuild test $(APPLE_PROJECT) -only-testing:VaultAppTests -destination 'platform=iOS Simulator,name=Vault iPhone' VAULT_FIXTURE_URL=$(VAULT_FIXTURE_URL); \
	else echo "apple-sim-test: no \"Vault iPhone\" simulator (see README.md), skipped"; fi

# The controls' real sizes (AppTests/LayoutTests): only a simulator draws the system's glass, the package's
# snapshots draw a flat stand-in. It makes its own simulator and deletes it, so it is never skipped.
apple-layout-test: apple-gen
	@sim=$$(xcrun simctl create "Vault layout" com.apple.CoreSimulator.SimDeviceType.iPhone-17) || exit 1; \
	trap 'xcrun simctl shutdown $$sim 2>/dev/null; xcrun simctl delete $$sim' EXIT; \
	xcrun simctl bootstatus $$sim -b >/dev/null && \
	xcodebuild test $(APPLE_PROJECT) -only-testing:VaultAppTests/LayoutTests -destination "platform=iOS Simulator,id=$$sim"

# The UI tests drive the app by touch and take long; ONLY names one class.
ONLY ?=
apple-ui-test: apple-gen
	xcodebuild test $(APPLE_PROJECT) -only-testing:VaultUITests$(if $(ONLY),/$(ONLY)) -destination 'platform=iOS Simulator,name=Vault iPhone'

apple-shots-sim: apple-gen
	VAULT_BUNDLE_ID=$(VAULT_BUNDLE_ID) VAULT_APP_NAME="$(VAULT_APP_NAME)" scripts/shots-sim.sh $(SCREENS)

apple-device: apple-gen
	@[ -n "$(DEVICE)" ] || { echo "usage: make apple-device DEVICE=<udid> (xcrun devicectl list devices)"; exit 2; }
	xcodebuild $(APPLE_PROJECT) -destination "platform=iOS,id=$(DEVICE)" -allowProvisioningUpdates -allowProvisioningDeviceRegistration build
	xcrun devicectl device install app --device $(DEVICE) "$(APPLE_DD)/Build/Products/Debug-iphoneos/$(VAULT_APP_NAME).app"
	xcrun devicectl device process launch --device $(DEVICE) $(VAULT_BUNDLE_ID)

apple-device-test: apple-gen
	@[ -n "$(DEVICE)" ] || { echo "usage: make apple-device-test DEVICE=<udid>"; exit 2; }
	xcodebuild test $(APPLE_PROJECT) -only-testing:VaultAppTests -destination 'platform=iOS,id=$(DEVICE)' -allowProvisioningUpdates VAULT_FIXTURE_URL=$(VAULT_FIXTURE_URL)
