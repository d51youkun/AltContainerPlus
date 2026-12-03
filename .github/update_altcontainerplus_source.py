#!/usr/bin/env python3
"""Update .github/apps_altcontainerplus.json from the nightly release assets.

Run in the release__nightly job after the IPAs are downloaded, so the
AltStore source always points at the real, current IPA sizes/URLs.
Falls back silently (exit 0) if assets are missing — the source keeps its
previous values.
"""
import copy
import json
import os
import plistlib
import sys
from datetime import datetime, timezone

SOURCE = ".github/apps_altcontainerplus.json"
ESIGN_SOURCE = ".github/apps_esign.json"
REPO = os.environ.get("GITHUB_REPOSITORY", "d51youkun/AltContainerPlus")

ASSETS = {
    "AltContainer": "AltContainer.ipa",
}


def build_description(app, version):
    """Release notes for one version entry.

    The header always names the version actually being published, and the
    body comes from .github/release_notes/<version>.txt when that file
    exists, so every release shows its own notes. Falls back to the app's
    generic versionDescription (with any stale version header stripped).
    """
    body = ""
    if version:
        notes_path = f".github/release_notes/{version}.txt"
        if os.path.exists(notes_path):
            with open(notes_path, encoding="utf-8") as f:
                body = f.read().strip()
    if not body:
        body = app.get("versionDescription", "").strip()
        lines = body.split("\n")
        if lines and lines[0].startswith("AltContainerPlus "):
            body = "\n".join(lines[1:]).strip()
    header = f"AltContainerPlus {version}" if version else "AltContainerPlus"
    return f"{header}\n{body}" if body else header


def write_esign_source(data):
    """(Re)generate the E-Sign source from the AltStore source data.

    E-Sign consumes the same AltStore-format JSON; only the source-level
    metadata differs (its own identifier/name/subtitle/description).
    Preserve that metadata from the existing apps_esign.json when present
    and mirror the app entries (including the versions list) from the
    AltStore source that was just updated.
    """
    meta = {}
    try:
        with open(ESIGN_SOURCE, encoding="utf-8") as f:
            existing = json.load(f)
        for key in ("name", "identifier", "subtitle", "description",
                    "iconURL", "tintColor", "website"):
            if existing.get(key):
                meta[key] = existing[key]
    except Exception:
        pass
    esign = {
        "name": meta.get("name", "AltContainerPlus"),
        "identifier": meta.get("identifier",
                               "com.d51youkun.altcontainerplus.esign"),
        "subtitle": meta.get("subtitle", "AltContainerPlus公式E-Signソース"),
        "description": meta.get(
            "description",
            "AltContainerPlusのE-Sign向けアプリソースです。\n\n"
            "E-SignのApp Sourceにこのソースを追加すると、AltContainerを"
            "E-Signからそのままインストール・リフレッシュできます。\n\n"
            "新ビルドが出ると自動で最新を指します。"),
        "iconURL": meta.get("iconURL", data.get("iconURL")),
        "tintColor": meta.get("tintColor", data.get("tintColor")),
        "website": meta.get("website", data.get("website")),
        "apps": copy.deepcopy(data.get("apps", [])),
    }
    with open(ESIGN_SOURCE, "w", encoding="utf-8") as f:
        json.dump(esign, f, ensure_ascii=False, indent=2)
        f.write("\n")
    print("E-Sign source updated")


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
        # Point the newest entry (and the app-level URL) at the immutable
        # version-tagged release asset, published by the workflow just
        # before this script runs. The nightly asset is mutable, so a
        # store holding a slightly stale cached source would download a
        # newer IPA than it expects and AltStore would refuse the install
        # (VerificationError 4). Older entries keep their existing URLs.
        if version:
            url = f"https://github.com/{REPO}/releases/download/{version}/{asset}"
        else:
            url = f"https://github.com/{REPO}/releases/download/nightly/{asset}"
        app["downloadURL"] = url
        app["size"] = size
        if version:
            app["version"] = version
        app["versionDate"] = now
        entry = {
            "version": app["version"],
            "date": now,
            "localizedDescription": build_description(app, app["version"]),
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
        write_esign_source(data)
    else:
        print("No IPA assets found; source left unchanged")
    return 0


if __name__ == "__main__":
    sys.exit(main())
