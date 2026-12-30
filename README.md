# Obert — an iPhone browser that opens paywalls

A native iPhone browser written in SwiftUI on Apple's WebKit engine (the only engine iOS allows). It includes the local **paywall reader** from the Chrome extension, so it needs no archive.is, no outside service and no CAPTCHA.

## Features
- **Tabs:** tab grid with thumbnails, private tabs (nothing stored), tabs reopen at launch, long-press a link to open it in a new or private tab.
- **Address bar:** Safari-style bar at the bottom with a progress line. Suggestions come from your search engine, bookmarks and history. Search engines: Google, DuckDuckGo, Bing, Ecosia and Startpage.
- **Paywall reader:**
  - shows a lock icon in the address bar when a page has a paywall, and unlocks it automatically or on tap;
  - can remove the overlay, read the full text from data built into the page, fetch a fresh copy without cookies, or as a last resort reload with paywall scripts blocked and cookies removed;
  - shows the result in a clean reader view, which you can save as a standalone `.html` snapshot;
  - lets you list sites to leave alone (sites you subscribe to).
- **Ads, trackers and pop-ups blocked by default:** EasyList, EasyList Spanish, EasyPrivacy and Fanboy's newsletter / notification / social lists, converted to WebKit content rules by `Tools/blocklists/build.py` (~125k rules). Each group can be turned off in Settings, or blocking turned off per site from the Aa menu. A weekly workflow (`blocklists.yml`) refreshes the lists and rebuilds the app.
- **Cookie banners:** answered with "reject" / "only necessary", or hidden when a site gives no choice.
- **Reader view, find on page, translate page, desktop/mobile site, page zoom, share, copy link.**
- **Discover:** a feed of stories about your interests in every new tab, like Chrome's (off until you turn it on). Interests are worked out on the phone from articles you read and searches you repeat, or added by hand; stories come from Bing News, fetched without cookies. Follow, hide or like from each card; manage it in Settings › Discover.
- **Bookmarks:** folders, favorites on the start page, edit and reorder. **Import from and export to Chrome** in Chrome's own bookmarks file format.
- **History:** grouped by day, searchable, clear the last hour, today or everything.
- **Downloads:** saved to Files › On My iPhone › Obert › Downloads, with Quick Look previews.
- **Passwords:** Chrome or iCloud passwords fill in through iOS AutoFill.
- **Also:** pull to refresh, swipe back and forward, links that open other apps (phone, maps, mail), error pages, dark mode, iPad support.

## Chrome compatibility
- **Signing in:** Obert presents itself to websites as Safari, so Google sign-in works normally inside it.
- **Passwords:** come from your Google account through iOS AutoFill (see INSTALL.md).
- **Bookmarks:** import and export with Chrome's standard bookmarks `.html` file.
- **Chrome Sync** (live syncing of bookmarks, history and tabs) only works in Google's own browsers, so it isn't available here.

## Build
CI (`.github/workflows/build.yml`) runs on GitHub's macOS servers. On every push it:
- generates the Xcode project with XcodeGen;
- runs the unit tests in the simulator;
- builds an unsigned `Obert.ipa` and publishes it as the **latest** release;
- takes simulator screenshots, including the paywall demo pages, and pushes them with the logs to the `ci-output` branch.

To build on a Mac:
```
brew install xcodegen
xcodegen generate
open Obert.xcodeproj
```

Installing on an iPhone: see **INSTALL.md**.

Readability.js © Mozilla, Apache-2.0 (`Browser/Resources/JS/Readability-LICENSE.md`).
