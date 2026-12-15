#!/bin/bash
# Compiles App.framework and places it in the published RewindBox 0.0.11 IPA.
# Needs macOS, Xcode 26.3 and Flutter 3.47.2. Used by GitHub Actions and
# Codemagic. MODE is test-lite (default), test or upgrade.
set -euo pipefail
cd "$(dirname "$0")/../.."
MODE="${MODE:-test-lite}"
BASE_URL="${BASE_URL:-https://github.com/TarbleFR/RewindBox/releases/download/0.0.11/RewindBox-0.0.11.ipa}"
export FLUTTER_SUPPRESS_ANALYTICS=true

flutter --version
flutter pub get --enforce-lockfile

flutter precache --ios
python3 packages/dolphin_internal_bridge/ci/build_support.py scaffold

DEFINES="$(python3 - <<'PY'
import base64, os
values = {
    'NEOSTATION_EXPERIMENTAL_STIKJIT_MELONX': 'true',
    'NEOSTATION_MELONX_BUNDLE_ID': 'com.nur.nx',
}
for name in ('SCREENSCRAPER_DEV_ID', 'SCREENSCRAPER_DEV_PASSWORD'):
    value = os.environ.get(name, '').strip()
    if value:
        values[name] = value
print(','.join(base64.b64encode(f'{k}={v}'.encode()).decode() for k, v in values.items()))
PY
)"
if [ -z "${SCREENSCRAPER_DEV_ID:-}" ]; then
  echo '::warning::No ScreenScraper developer credentials: scraping will not work in this build.'
fi
mkdir -p build/ultimate/products
# The arguments Xcode passes in a release build (flutter_tools/bin/xcode_backend.dart).
flutter assemble --no-version-check \
  --output="$PWD/build/ultimate/products/" \
  -dTargetPlatform=ios \
  -dTargetFile=lib/main.dart \
  -dBuildMode=release \
  -dConfiguration=Release \
  -dIosArchs=arm64 \
  -dSdkRoot="$(xcrun --sdk iphoneos --show-sdk-path)" \
  -dTreeShakeIcons=true \
  -dTrackWidgetCreation=false \
  -dDartObfuscation=false \
  -dAction=build \
  -dSrcRoot="$PWD/ios" \
  --DartDefines="$DEFINES" \
  release_ios_bundle_flutter_assets
ls -la build/ultimate/products/App.framework

curl --fail --location --retry 3 --output build/ultimate/base.ipa "$BASE_URL"

mkdir -p build/ultimate/out
python3 -B build-utils/ultimate/graft_ipa.py \
  --base build/ultimate/base.ipa \
  --framework build/ultimate/products/App.framework \
  --mode "$MODE" \
  --output "build/ultimate/out/RewindBox-Ultimate-$MODE.ipa" \
  | tee build/ultimate/out/receipt.json
