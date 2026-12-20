.PHONY: brands check-brands generate check-generate lint format test-ios test-ipad test-tvos test-mac test-admin test-admin-ipad test-admin-mac build-all screenshots check-store
# One brand's apps: `make generate BRAND=testbrand` (default: Al Ummah Now). docs/BRANDS.md
generate: ; AUN_BRAND=$(or $(BRAND),default) scripts/generate.sh --quiet
# Fails when make generate or a package resolve changes or adds any file: project.yml is not the full source of each
# Info.plist, or the committed Package.resolved is not what this Xcode resolves.
check-generate: generate
	xcodebuild -resolvePackageDependencies -workspace AlUmmahNow.xcworkspace -scheme ViewerIOS \
	  -derivedDataPath build/DerivedData -quiet
	git diff --exit-code
	test -z "$$(git status --porcelain)" || { git status --porcelain; exit 1; }
# After a change to brands.json or brands/<id>/apple.json
brands: ; python3 scripts/brands.py generate
check-brands: ; python3 scripts/brands.py generate --check && python3 scripts/brands.py check && python3 scripts/test_brands.py
lint: ; scripts/ci.sh lint
format: ; xcrun swift-format format -i -r Apps Packages UITests
test-ios: generate ; scripts/ci.sh ios
test-ipad: generate ; scripts/ci.sh ipad
test-tvos: generate ; scripts/ci.sh tvos
test-mac: generate ; scripts/ci.sh mac
test-admin: generate ; scripts/ci.sh admin
test-admin-ipad: generate ; scripts/ci.sh admin-ipad
test-admin-mac: generate ; scripts/ci.sh admin-mac
build-all: generate ; scripts/ci.sh studio
screenshots: generate ; scripts/screenshots.sh $(or $(APP),all)
check-store: ; python3 scripts/check-store-metadata.py && scripts/test-release-version.sh
