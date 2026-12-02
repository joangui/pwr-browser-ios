#!/usr/bin/env python3
"""Writes the SideStore / AltStore source (source.json) for the build that was just made.

usage: make_source.py IPA VERSION BUILD NOTES OUT
The source and the IPA are both attached to the "latest" GitHub release, so the URLs never change:
SideStore compares VERSION/BUILD with the installed app and offers the update.
"""
import json
import os
import sys
from datetime import datetime, timezone

REPO = os.environ.get("GITHUB_REPOSITORY", "joangui/pwr-browser-ios")
BASE = f"https://github.com/{REPO}/releases/download/latest"
ICON = f"https://raw.githubusercontent.com/{REPO}/main/Browser/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png"


def main():
    ipa, version, build, notes, out = sys.argv[1:6]
    size = os.path.getsize(ipa)
    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    description = ("A private browser that reads past paywalls, blocks ads, trackers and pop-ups, "
                   "keeps a Reading List for offline reading and can read articles aloud.")
    app = {
        "name": "Obert",
        "bundleIdentifier": "com.joanguisado.obert",
        "developerName": "Joan Guisado",
        "subtitle": "The open web, without walls.",
        "localizedDescription": description,
        "iconURL": ICON,
        "tintColor": "#FF922B",
        "category": "utilities",
        "screenshots": [],
        "versions": [{
            "version": version,
            "buildVersion": build,
            "date": now,
            "localizedDescription": notes,
            "downloadURL": f"{BASE}/Obert.ipa",
            "size": size,
            "minOSVersion": "17.0",
        }],
        "appPermissions": {"entitlements": [], "privacy": {}},
        # legacy fields read by older AltStore / SideStore versions
        "version": version,
        "versionDate": now,
        "versionDescription": notes,
        "downloadURL": f"{BASE}/Obert.ipa",
        "size": size,
    }
    source = {
        "name": "Obert",
        "identifier": "com.joanguisado.obert.source",
        "subtitle": "Builds of Obert from GitHub",
        "sourceURL": f"{BASE}/source.json",
        "iconURL": ICON,
        "tintColor": "#FF922B",
        "website": f"https://github.com/{REPO}",
        "apps": [app],
        "news": [],
    }
    with open(out, "w") as f:
        json.dump(source, f, indent=2, ensure_ascii=False)
    print(f"source.json: Obert {version} ({build}), {size} bytes")


if __name__ == "__main__":
    main()
