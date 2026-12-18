#!/usr/bin/env bash
# Build a relocatable simulator test bundle. The test jobs unpack it without rebuilding.
set -euo pipefail
cd "$(dirname "$0")/.."

scheme="${1:?iOS scheme required}"
output="${2:?archive path required}"
derived="${AUN_DERIVED_DATA:-build/DerivedData}"
shift 2

# All consumers use the same runner architecture as the build job.
architecture=$(uname -m)

xcodebuild build-for-testing -workspace AlUmmahNow.xcworkspace -scheme "$scheme" \
  -destination 'generic/platform=iOS Simulator' -configuration Debug -derivedDataPath "$derived" \
  -disableAutomaticPackageResolution -skipPackagePluginValidation -skipMacroValidation \
  -jobs 2 -quiet ARCHS="$architecture" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO "$@"

products="$derived/Build/Products"
runs=("$products"/"$scheme"_*.xctestrun)
[[ ${#runs[@]} == 1 && -f "${runs[0]}" ]]
mkdir -p "$(dirname "$output")"
tar -czf "$output" -C "$products" --exclude='*.dSYM' Debug-iphonesimulator "$(basename "${runs[0]}")"
