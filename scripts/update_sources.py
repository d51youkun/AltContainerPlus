#!/usr/bin/env python3
"""Update the published AltStore-format sources for a rebuild release.

From StickContainer 8.3.0 on, the public sources
(.github/apps_altcontainerplus.json and .github/apps_esign.json,
served to clients from the nightly release assets) describe the app
as "StickContainer" and point at the newest rebuild release, so a
new version can be installed entirely from the source inside the
built-in store.

This script rewrites both JSONs in place:
  * source name / app name -> "StickContainer"
  * app version, size, versionDate and downloadURL -> this release
    (downloadURL is the version-tagged rebuild-<version> asset)
  * a new entry is prepended to the app's "versions" history
    (built from the release notes bullet lines)
  * iconURL (source- and app-level) -> the official icon, served
    from the nightly assets (AppIcon1024.png)
  * a news item for this release is prepended to the source's
    "news" (and news from the old AltContainerPlus line, whose
    identifiers start with "altcontainerplus-", is dropped)

Usage:
  update_sources.py --version 8.3.0 --ipa StickContainer.ipa \
      --notes release_notes/8.3.0.txt --repo-dir .
"""

import argparse
import json
import os
import sys
import urllib.request
from datetime import datetime, timezone

# NOTE: the GitHub repository is still named AltContainerPlus.
# Renaming it to StickContainer needs the Administration
# permission, which the automation token does not have; until the
# owner renames it in the repo settings, all URLs must keep the
# current name (GitHub redirects the old name after a rename, so
# flipping this constant afterwards is safe).
REPO = "d51youkun/AltContainerPlus"
ICON_URL = (
    f"https://github.com/{REPO}/releases/download/nightly/AppIcon1024.png"
)
BUNDLE_ID = "com.kdt.livecontainer"
APP_NAME = "StickContainer"
DEVELOPER_NAME = "StickContainerチーム"
TINT_COLOR = "#0D61D9"  # the store accent (RGB 0.05 / 0.38 / 0.85)
DESCRIPTION = (
    "iOSアプリを実際にインストールせずに実行できます！\n\n"
    "iPad最適化UI・完全日本語・高速起動対応。"
    "署名・インストール・リフレッシュとJIT有効化を1つに統合した"
    "内蔵アプリ「StickContainer」を同梱しています。"
)
FILES = ["apps_altcontainerplus.json", "apps_esign.json"]


def load_source(repo_dir, filename):
    path = os.path.join(repo_dir, ".github", filename)
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            return json.load(f), path
    url = f"https://github.com/{REPO}/releases/download/nightly/{filename}"
    print(f"{filename}: not in repo, downloading {url}")
    with urllib.request.urlopen(url) as response:
        return json.load(response), path


def notes_bullets(notes_path):
    bullets = []
    with open(notes_path, encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\n")
            if line.startswith("- "):
                bullets.append(line)
    return bullets


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--version", required=True)
    parser.add_argument("--ipa", required=True)
    parser.add_argument("--notes", required=True)
    parser.add_argument("--repo-dir", default=".")
    args = parser.parse_args()

    size = os.path.getsize(args.ipa)
    now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    download_url = (
        f"https://github.com/{REPO}/releases/download/"
        f"rebuild-{args.version}/StickContainer.ipa"
    )
    bullets = notes_bullets(args.notes)
    version_description = "\n".join(bullets[:6]) or f"StickContainer {args.version}"
    entry_description = f"StickContainer {args.version}\n" + "\n".join(bullets)

    news_caption = version_description.split("\n")[0].lstrip("- ").strip()
    news_item = {
        "title": f"StickContainer {args.version}",
        "identifier": f"stickcontainer-{args.version}",
        "caption": news_caption or f"StickContainer {args.version} を公開しました。",
        "date": now,
        "tintColor": TINT_COLOR,
        "appID": BUNDLE_ID,
        "notify": True,
    }

    for filename in FILES:
        data, path = load_source(args.repo_dir, filename)
        data["name"] = APP_NAME
        data["iconURL"] = ICON_URL
        # Prepend this release's news; drop the old AltContainerPlus
        # line's items so the feed only shows the current product.
        news = [
            item for item in data.get("news", [])
            if item.get("identifier") != news_item["identifier"]
            and not str(item.get("identifier", "")).startswith("altcontainerplus-")
        ]
        news.insert(0, news_item)
        data["news"] = news[:10]
        for app in data.get("apps", []):
            if app.get("bundleIdentifier") != BUNDLE_ID:
                continue
            app["name"] = APP_NAME
            app["developerName"] = DEVELOPER_NAME
            app["tintColor"] = TINT_COLOR
            app["iconURL"] = ICON_URL
            app["localizedDescription"] = DESCRIPTION
            app["version"] = args.version
            app["versionDate"] = now
            app["size"] = size
            app["downloadURL"] = download_url
            app["versionDescription"] = version_description
            versions = [v for v in app.get("versions", []) if v.get("version") != args.version]
            versions.insert(0, {
                "version": args.version,
                "date": now,
                "localizedDescription": entry_description,
                "downloadURL": download_url,
                "size": size,
                "buildVersion": args.version,
            })
            app["versions"] = versions[:10]
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=2, sort_keys=True)
            f.write("\n")
        print(f"{filename}: updated to StickContainer {args.version} "
              f"(size {size}, {download_url})")


if __name__ == "__main__":
    sys.exit(main())
