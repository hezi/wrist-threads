#!/usr/bin/env bash
# Archive -> export a development-signed .ipa (with embedded Watch app) + OTA manifest ->
# stage in build/ota/serve for a self-hosted HTTPS server.
# Configure OTA_HOST in Local.xcconfig (e.g. OTA_HOST = example.com/wristthreads)
# or pass OTA_BASE_URL=https://example.com/wristthreads in the environment.
set -euo pipefail
cd "$(dirname "$0")"

SCHEME=WristThreads
OUT=build/ota
SERVE="$PWD/$OUT/serve"
IPA=WristThreads.ipa
ICON_SRC="$PWD/ota-icon.png"

BASE="${OTA_BASE_URL:-}"
if [ -z "$BASE" ] && [ -f Local.xcconfig ]; then
  OTA_HOST_VAL="$(awk -F'=' '/^[[:space:]]*OTA_HOST[[:space:]]*=/{sub(/^[[:space:]]+/, "", $2); sub(/[[:space:]]+$/, "", $2); print $2; exit}' Local.xcconfig)"
  if [ -n "$OTA_HOST_VAL" ]; then
    case "$OTA_HOST_VAL" in
      http://*|https://*) BASE="${OTA_HOST_VAL%/}" ;;
      *) BASE="https://${OTA_HOST_VAL%/}" ;;
    esac
  fi
fi

if [ -z "$BASE" ]; then
  echo "error: set OTA_HOST in Local.xcconfig or pass OTA_BASE_URL=https://your-host/wristthreads" >&2
  exit 1
fi

mkdir -p "$OUT" "$SERVE"
xcodegen generate --quiet
BUILDNUM="$(date +%Y%m%d%H%M%S)"

echo "-> archiving $SCHEME (build $BUILDNUM)"
xcodebuild -project WristThreads.xcodeproj -scheme "$SCHEME" \
  -destination 'generic/platform=iOS' \
  -archivePath "$OUT/WristThreads.xcarchive" \
  CURRENT_PROJECT_VERSION="$BUILDNUM" \
  -allowProvisioningUpdates -quiet archive

cat > "$OUT/exportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>debugging</string>
  <key>manifest</key><dict>
    <key>appURL</key><string>${BASE}/${IPA}</string>
    <key>displayImageURL</key><string>${BASE}/icon57.png</string>
    <key>fullSizeImageURL</key><string>${BASE}/icon512.png</string>
  </dict>
</dict></plist>
EOF

echo "-> exporting signed .ipa"
rm -rf "$OUT/export"
xcodebuild -exportArchive \
  -archivePath "$OUT/WristThreads.xcarchive" \
  -exportOptionsPlist "$OUT/exportOptions.plist" \
  -exportPath "$OUT/export" \
  -allowProvisioningUpdates -quiet

echo "-> verifying embedded Watch app inside .ipa"
unzip -Z1 "$OUT/export/$IPA" | grep "Payload/WristThreads.app/Watch/WristThreadsWatch.app/" >/dev/null || {
  echo "error: embedded Watch app missing from $IPA" >&2
  exit 1
}

echo "-> staging $SERVE"
rm -f "$SERVE/$IPA" "$SERVE/manifest.plist" "$SERVE/icon57.png" "$SERVE/icon512.png"
cp "$OUT/export/$IPA" "$SERVE/$IPA"
cp "$OUT/export/manifest.plist" "$SERVE/manifest.plist"
sips -z 57 57 "$ICON_SRC" --out "$SERVE/icon57.png" >/dev/null
sips -z 512 512 "$ICON_SRC" --out "$SERVE/icon512.png" >/dev/null
printf '%s' "$BUILDNUM" > "$SERVE/build.txt"

cat > "$SERVE/index.html" <<HTML
<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>WristThreads</title><style>
:root{color-scheme:light dark}html,body{margin:0;height:100%;font-family:ui-rounded,-apple-system,system-ui,sans-serif;background:#0e1017;color:#f3f4f6}
@media (prefers-color-scheme:light){html,body{background:#f7f8fb;color:#111827}}
.wrap{min-height:100%;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:22px;text-align:center;padding:32px}
img{width:120px;height:120px;border-radius:27px;box-shadow:0 10px 40px rgba(0,0,0,.3)}
h1{font-weight:800;letter-spacing:-.5px;margin:0;font-size:28px}
p{margin:0;opacity:.72;font-size:14px;max-width:32ch}
a.install{display:inline-block;padding:15px 34px;border-radius:999px;font-size:17px;font-weight:800;text-decoration:none;color:#052e16;background:#34d399;box-shadow:0 8px 24px rgba(16,185,129,.28)}
.b{opacity:.55;font-size:12px;max-width:34ch}
</style></head><body><div class="wrap">
<img src="icon512.png" alt="WristThreads">
<h1>WristThreads</h1>
<p>Agent threads on Apple Watch.</p>
<a class="install" href="itms-services://?action=download-manifest&url=${BASE}/manifest.plist">Install WristThreads</a>
<div class="b">build ${BUILDNUM} · Settings › General › VPN &amp; Device Management</div>
</div></body></html>
HTML

plutil -lint "$SERVE/manifest.plist" >/dev/null
grep -q "<string>${BASE}/${IPA}</string>" "$SERVE/manifest.plist" || { echo "manifest appURL mismatch" >&2; exit 1; }
[ "$(stat -f%z "$SERVE/$IPA")" -gt 50000 ] || { echo "ipa suspiciously small" >&2; exit 1; }

echo "-> verifying live OTA"
for path in "" manifest.plist "$IPA" icon57.png icon512.png build.txt; do
  url="$BASE/$path"
  code="$(curl -sI -o /dev/null -w '%{http_code}' --max-time 15 "$url" || true)"
  [ "$code" = 200 ] || { echo "error: $url returned $code" >&2; exit 1; }
  echo "  200 $url"
done
echo "staged: ${BASE}/"
