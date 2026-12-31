#!/bin/bash
# Builds Obert for the iOS simulator, runs it against real sites and the mock paywall pages,
# and saves screenshots into ./screenshots. Used by CI; works on any Mac with Xcode.
set -uo pipefail
UDID="$1"
BUNDLE=com.joanguisado.obert
APP=build/sim/Build/Products/Debug-iphonesimulator/Obert.app
mkdir -p screenshots

xcodebuild build -project Obert.xcodeproj -scheme Obert -configuration Debug \
  -destination "id=$UDID" -derivedDataPath build/sim CODE_SIGNING_ALLOWED=NO -quiet || exit 1

python3 Tools/mock_paywall_server.py > mock-server.log 2>&1 &
SERVER=$!

xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl status_bar "$UDID" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4 || true
xcrun simctl install "$UDID" "$APP"

shot() {
  local name=$1 wait=$2; shift 2
  xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
  xcrun simctl launch "$UDID" "$BUNDLE" "$@" >/dev/null
  sleep "$wait"
  xcrun simctl io "$UDID" screenshot "screenshots/$name.png" >/dev/null 2>&1
  echo "captured $name"
}

shot 01-start-page            6
shot 02-website              14 -openURL "https://en.wikipedia.org/wiki/Barcelona"
shot 03-paywall-data-reader  14 -openURL "http://127.0.0.1:8080/jsonld"
shot 04-paywall-overlay      14 -openURL "http://127.0.0.1:8080/soft"
shot 05-address-suggestions   7 -editAddress
shot 06-tab-switcher         16 -openURL "https://www.apple.com/" -extraTabs "https://github.com/,https://www.uoc.edu/" -showTabs
shot 07-settings              6 -showSettings
shot 08-bookmarks             6 -showBookmarks
shot 10-listen-to-page       22 -openURL "https://en.wikipedia.org/wiki/Barcelona" -listen
shot 11-reading-list          8 -demoReadingList -showReadingList
shot 12-ai-assistant         10 -openURL "https://en.wikipedia.org/wiki/Barcelona" -showAI
shot 13-ai-claude-account    30 -openURL "https://en.wikipedia.org/wiki/Barcelona" -aiAccount claude -showAI
shot 14-ai-chatgpt-account   30 -openURL "https://en.wikipedia.org/wiki/Barcelona" -aiAccount chatgpt -showAI
shot 15-discover              22 -demoDiscover -scrollToDiscover
shot 16-discover-settings      7 -demoDiscover -showDiscoverSettings
shot 17-discover-new-tab      14 -demoDiscover -dismissedUpdateBuild 999999
xcrun simctl ui "$UDID" appearance dark
shot 09-dark-website         14 -openURL "https://www.bbc.com/news"
xcrun simctl ui "$UDID" appearance light

kill $SERVER 2>/dev/null || true
echo "--- mock server log"; cat mock-server.log
