#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd)"
cd "$root/upstream"
test "$(git rev-parse HEAD)" = 9bea488e8e4e16882edf85b66586431980a75ad3
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
command -v xcodegen >/dev/null || brew install xcodegen
rustup toolchain install stable --profile minimal
export RUSTUP_TOOLCHAIN=stable
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
cargo fetch --locked --target aarch64-apple-ios --target aarch64-apple-darwin
bash scripts/mobile/build-rust-ios.sh
(cd apps/ios && xcodegen generate)

build_dir="$(mktemp -d)"
xcodebuild -quiet -project apps/ios/Captae.xcodeproj -scheme Captae \
  -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath "$build_dir/derived" CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= ARCHS=arm64 build

mkdir -p "$build_dir/Payload" "$root/dist"
app="$build_dir/Payload/Captae.app"
ditto "$build_dir/derived/Build/Products/Release-iphoneos/Captae.app" "$app"
framework="$app/Frameworks/CaptaeKit.framework"
extension="$app/PlugIns/CaptaeShare.appex"
for bundle in "$framework" "$extension" "$app"; do
  binary="$bundle/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$bundle/Info.plist")"
  xcrun lipo "$binary" -verify_arch arm64
  xcrun vtool -show-build "$binary" | awk '$1 == "platform" && ($2 == "IOS" || $2 == "2") { ios=1 } END { exit !ios }'
done
test "$(/usr/libexec/PlistBuddy -c 'Print :DTPlatformName' "$app/Info.plist")" = iphoneos
test "$(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$app/Info.plist")" = 26.0

# An ad-hoc signature records the original App Group for re-signing.
# It uses no developer identity or provisioning profile.
codesign --force --sign - --timestamp=none "$framework"
codesign --force --sign - --timestamp=none --generate-entitlement-der \
  --entitlements apps/ios/CaptaeShare/CaptaeShare.entitlements "$extension"
codesign --force --sign - --timestamp=none --generate-entitlement-der \
  --entitlements apps/ios/Captae/Captae.entitlements "$app"
for bundle in "$app" "$extension"; do
  codesign -d --entitlements - --xml "$bundle" > "$build_dir/entitlements.plist"
  test "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.application-groups:0' "$build_dir/entitlements.plist")" = group.app.captae.mobile
done
codesign --verify --deep --strict "$app"

ipa=Captae-v0.5.0-iPhone-arm64.ipa
(cd "$build_dir" && /usr/bin/zip -q -y -r "$root/dist/$ipa" Payload)
(cd "$root/dist" && unzip -tq "$ipa" && shasum -a 256 "$ipa" > "$ipa.sha256")
