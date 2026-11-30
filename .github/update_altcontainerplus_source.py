#!/usr/bin/env python3
"""Update .github/apps_altcontainerplus.json from the nightly release assets.

Run in the release__nightly job after the IPAs are downloaded, so the
AltStore source always points at the real, current IPA sizes/URLs.
Falls back silently (exit 0) if assets are missing — the source keeps its
previous values.
"""
import json
import os
import plistlib
import sys
from datetime import datetime, timezone

SOURCE = ".github/apps_altcontainerplus.json"
REPO = os.environ.get("GITHUB_REPOSITORY", "d51youkun/AltContainerPlus")

ASSETS = {
    "AltContainer": "AltContainer.ipa",
}


def main() -> int:
    try:
        with open(SOURCE, encoding="utf-8") as f:
            data = json.load(f)
    except Exception as e:
        print(f"cannot read {SOURCE}: {e}")
        return 0

    version = None
    build_version = None
    try:
        with open("LiveContainer/Info.plist", "rb") as f:
            plist = plistlib.load(f)
            version = plist["CFBundleShortVersionString"]
            build_version = plist.get("CFBundleVersion")
    except Exception:
        pass

    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    changed = False
    for app in data.get("apps", []):
        asset = ASSETS.get(app.get("name", ""))
        if not asset or not os.path.exists(asset):
            continue
        size = os.path.getsize(asset)
        url = f"https://github.com/{REPO}/releases/download/nightly/{asset}"
        app["downloadURL"] = url
        app["size"] = size
        if version:
            app["version"] = version
        app["versionDate"] = now
        entry = {
            "version": app["version"],
            "date": now,
            "localizedDescription": app.get("versionDescription", ""),
            "downloadURL": url,
            "size": size,
        }
        if build_version:
            entry["buildVersion"] = build_version
        versions = [v for v in app.get("versions", []) if v.get("version") != app["version"]]
        versions.insert(0, entry)
        app["versions"] = versions[:10]
        changed = True

    if changed:
        with open(SOURCE, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=2)
            f.write("\n")
        print("AltContainerPlus source updated")
    else:
        print("No IPA assets found; source left unchanged")
    return 0


if __name__ == "__main__":
    sys.exit(main())
