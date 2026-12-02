# Installing Obert on your iPhone (no App Store, free Apple ID)

GitHub builds an **unsigned** `Obert.ipa` on every push to `main` and attaches it to the
[**latest** release](../../releases/tag/latest).
A free Apple ID can sign it for your own iPhone. That signature lasts **7 days**, after which the app must be refreshed. You can do this by hand with Sideloadly, or let AltStore/SideStore do it automatically.

## Recommended — SideStore with automatic updates
Every build on GitHub publishes the IPA **and** a SideStore source, so SideStore can find new versions on its own.

1. In **SideStore › Sources › +**, add:
   `https://github.com/joangui/pwr-browser-ios/releases/download/latest/source.json`
2. Open the Obert source and tap **Get** to install it (this also takes over a copy installed with Sideloadly; your data stays).
3. When a new build is ready, SideStore shows it under **My Apps › Updates** → tap **Update**.
   Obert also shows an “Obert x.y is available” card on its start page; **Update** there opens SideStore on the new build.
4. SideStore refreshes the 7-day signature on the phone, with its VPN helper switched on.

## Option A — Sideloadly (simplest, Mac or Windows)
1. Download `Obert.ipa` from the latest release.
2. Install **Sideloadly** from sideloadly.io and connect your iPhone with a cable. Tap "Trust this computer" on the phone.
3. Drag `Obert.ipa` into Sideloadly, type your Apple ID and press **Start**.
   You can create a separate Apple ID just for signing if you prefer.
4. On the iPhone, approve the developer profile:
   **Settings › General › VPN & Device Management ›** your Apple ID **› Trust**.
5. Turn on Developer Mode if iOS asks:
   **Settings › Privacy & Security › Developer Mode** → on, then restart.
6. Every 7 days, plug the phone in and press **Start** again. Your data (tabs, bookmarks, history) is kept.

## Option B — AltStore (refreshes itself)
1. Install **AltServer** on your Mac or PC from altstore.io, then use it to install **AltStore** on the iPhone.
2. Open `Obert.ipa` on the iPhone (Files › Share › AltStore), or in AltStore go to **My Apps › +**.
3. AltStore re-signs the app in the background over Wi‑Fi while AltServer is running on your computer.
   **SideStore** does the same without needing the computer after the first setup.

## Limits of a free Apple ID
- Up to 3 sideloaded apps at once, and up to 10 new app IDs a week.
- Re-sign every 7 days. If the signature expires, the app won't open until you refresh it, but nothing is lost.
- With a paid developer account (99 €/year) the signature lasts a year.

## After installing
- **Chrome passwords:** go to Settings › General › AutoFill & Passwords › turn on **Chrome** (the Chrome app must be installed and signed in).
- **Chrome bookmarks:** on your computer, open Chrome › Bookmark manager › ⋮ › **Export bookmarks**. Send the file to the iPhone, then in Obert go to Settings › **Import Bookmarks from Chrome**.
