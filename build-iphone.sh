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
# Xcode 26.6 times out while inferring the result type of the nested row-width expression.
git apply - <<'PATCH'
diff --git a/apps/ios/Captae/Downloads/DownloadsView.swift b/apps/ios/Captae/Downloads/DownloadsView.swift
--- a/apps/ios/Captae/Downloads/DownloadsView.swift
+++ b/apps/ios/Captae/Downloads/DownloadsView.swift
@@ -265,6 +265,11 @@ struct CenteredFlow: Layout {
     let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
     let rows = lines(sizes, width: width)
     let height = rows.reduce(CGFloat(0)) { h, row in h + (row.map { sizes[$0].height }.max() ?? 0) } + lineSpacing * CGFloat(max(rows.count - 1, 0))
-    let widest = rows.map { row in row.reduce(CGFloat(0)) { $0 + sizes[$1].width } + spacing * CGFloat(max(row.count - 1, 0)) }.max() ?? 0
+    let widths: [CGFloat] = rows.map { row in
+      let contentWidth = row.reduce(CGFloat.zero) { total, index in total + sizes[index].width }
+      let gapCount = max(row.count - 1, 0)
+      return contentWidth + spacing * CGFloat(gapCount)
+    }
+    let widest = widths.max() ?? 0
     return CGSize(width: proposal.width ?? widest, height: height)
   }
PATCH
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
