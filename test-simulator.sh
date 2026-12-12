#!/usr/bin/env bash
# Smoke-test the released UI with a separate simulator build and loopback-only fixtures.
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
cd "$root/upstream"
tmp="$(mktemp -d)"
runtime="$(xcrun simctl list --json runtimes | python3 -c '
import json, sys
runtime = max((r for r in json.load(sys.stdin)["runtimes"] if r["isAvailable"] and ".iOS-26-" in r["identifier"]), key=lambda r: r["version"])
print(runtime["identifier"])
')"
device="$(xcrun simctl create "Captae UI test" com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro-Max "$runtime")"
echo "Testing iPhone 16 Pro Max on $runtime"
xcodebuild -quiet -project apps/ios/Captae.xcodeproj -scheme Captae \
  -configuration Release -sdk iphonesimulator -destination "id=$device" \
  -derivedDataPath "$tmp/derived" CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO DEVELOPMENT_TEAM= ARCHS=arm64 \
  MARKETING_VERSION=0.3.3 CURRENT_PROJECT_VERSION=4 build
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
app="$tmp/derived/Build/Products/Release-iphonesimulator/Captae.app"
xcrun simctl install "$device" "$app"
bundle=app.captae.mobile
data="$(xcrun simctl get_app_container "$device" "$bundle" data)"
queue="$data/Library/Application Support/Captae"
mkdir -p "$queue" "$root/smoke" "$tmp/site/note/9000001"
cat > "$tmp/site/note/9000001/index.html" <<'HTML'
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta charset="utf-8">
<title>图文识别测试</title>
<meta property="og:image" content="/unrelated.jpg">
<style>body{font:17px system-ui;margin:24px;color:#263340}section{display:grid;grid-template-columns:1fr 1fr;gap:10px}img{width:100%;border-radius:12px}p{color:#516477;font-size:14px}</style>
<main data-e2e="note-detail"><h2>图文识别测试</h2><p>本机测试页面 · 四张示例图片</p>
<section data-e2e="player-container"></section>
<aside data-e2e="feed-active-video" data-e2e-vid="9000001"><img hidden src="/a.png?related"></aside>
</main>
<script>
setTimeout(() => {
  for (const key of 'abcd') {
    document.querySelector('section').insertAdjacentHTML('beforeend',
      '<div class="dySwiperSlide"><div><img src="/'+key+'.png"><div><img hidden src="/a.png?deco"></div></div></div>');
  }
},2200);
</script>
HTML
python3 - "$tmp/site" <<'PY'
from pathlib import Path
import sys, zlib, struct
def chunk(t, data):
    return struct.pack('>I',len(data)) + t + data + struct.pack('>I',zlib.crc32(t+data))
for key, color in zip('abcd', ['A9CEEC','EED5A3','93CBB7','BCB6ED']):
    header = struct.pack('>2I5B',360,440,8,2,0,0,0)
    pixels = (b'\0'+bytes.fromhex(color)*360)*440
    Path(sys.argv[1],key+'.png').write_bytes(b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',header)+chunk(b'IDAT',zlib.compress(pixels))+chunk(b'IEND',b''))
PY
python3 -u -m http.server 18575 --bind 127.0.0.1 --directory "$tmp/site" > "$tmp/http.log" 2>&1 &
server=$!
trap 'kill "$server" 2>/dev/null || true; xcrun simctl shutdown "$device" || true' EXIT
cat > "$queue/outbox.json" <<'JSON'
[{"id":"B43704F2-B82E-465C-8084-DF76642402CF","url":"http://127.0.0.1:18575/note/9000001/","target":"phone","audioOnly":false,"computerOnly":false,"needsBrowser":true,"createdAt":800000000}]
JSON
# When a simulator has an App Group, the app reads the shared queue instead.
group="$(xcrun simctl get_app_container "$device" "$bundle" group.app.captae.mobile 2>/dev/null || true)"
if [[ -n "$group" && -d "$group" ]]; then
  cp "$queue/outbox.json" "$group/outbox.json"
fi
xcrun simctl launch "$device" "$bundle" -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN
for attempt in {1..25}; do
  if grep -q 'GET /note/9000001/ HTTP/1.1" 200' "$tmp/http.log"; then break; fi
  sleep 1
done
# A cold WebKit process may finish loading the page before the first scan returns.
# Wait for the visible download button. This tests the Release UI without changing it.
cat > "$tmp/check-button.swift" <<'SWIFT'
import Foundation
import CoreGraphics
import ImageIO
let path = URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL
guard let file = CGImageSourceCreateWithURL(path, nil),
      let screenshot = CGImageSourceCreateImageAtIndex(file, 0, nil),
      let bitmap = CGContext(data: nil, width: 100, height: 210, bitsPerComponent: 8,
                             bytesPerRow: 100, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
else { fatalError("Cannot read simulator screenshot") }
bitmap.draw(screenshot, in: CGRect(x: 0, y: 0, width: 100, height: 210))
let pixels = bitmap.data!.assumingMemoryBound(to: UInt8.self)
let wideRows = (170..<210).filter { row in
    (0..<100).filter { x in pixels[100 * row + x] < 140 }.count >= 65
}
print("Rows with a wide download button:", wideRows.count)
exit(wideRows.count >= 4 ? 0 : 1)
SWIFT
xcrun swiftc "$tmp/check-button.swift" -o "$tmp/check-button"
detected=0
for attempt in {1..7}; do
  sleep 5
  xcrun simctl io "$device" screenshot "$tmp/browser.png"
  if "$tmp/check-button" "$tmp/browser.png"; then
    detected=1
    break
  fi
done
sips -Z 1050 "$tmp/browser.png" --out "$root/smoke/browser.png"
cat "$tmp/http.log"
grep -q 'GET /note/9000001/ HTTP/1.1" 200' "$tmp/http.log"
test "$detected" -eq 1

# Relaunch with a second queued item. Save the fixture to Files in this throwaway simulator.
xcrun simctl terminate "$device" "$bundle"
python3 - "$tmp/site/media.png" "$queue" "$group" <<'PY'
import base64, json, sys
from pathlib import Path
Path(sys.argv[1]).write_bytes(base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGPQ6PkAAAKEAaXHYdDzAAAAAElFTkSuQmCC"))
for folder in sys.argv[2:]:
    if not folder or not Path(folder).is_dir():
        continue
    f = Path(folder) / "outbox.json"
    tasks = json.loads(f.read_text())
    tasks.append(dict(id="8D275CF7-3194-4E42-AB87-F02F80E4B54C", title="Example", url="http://127.0.0.1:18575/media.png", pageURL="http://127.0.0.1:18575/index.html", target="phone", computerOnly=False, audioOnly=False, directKind="image", createdAt=800000001))
    f.write_text(json.dumps(tasks))
PY
xcrun simctl launch "$device" "$bundle" -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN -saveTo "都存到文件"
python3 - "$queue/Downloads" "$tmp/site/media.png" <<'PY'
from pathlib import Path
import sys, time
expected = Path(sys.argv[2]).read_bytes()
for _ in range(40):
    if any(f.read_bytes() == expected for f in Path(sys.argv[1]).rglob("*.png")):
        print("iPhone simulator saved the expected image bytes")
        break
    time.sleep(0.5)
else:
    raise SystemExit("Missing or incorrect downloaded image")
PY
sleep 3
xcrun simctl io "$device" screenshot "$tmp/downloads.png"
sips -Z 1050 "$tmp/downloads.png" --out "$root/smoke/downloads.png"
cat "$tmp/http.log"
test "$(grep -c 'GET /note/9000001/ HTTP/1.1" 200' "$tmp/http.log")" -eq 1
