#!/usr/bin/env python3
"""Patch bundle IDs (app + extensions) and iPad orientations before codesign."""
import os
import plistlib
import sys
from pathlib import Path

ALL_ORIENTATIONS = [
    "UIInterfaceOrientationPortrait",
    "UIInterfaceOrientationPortraitUpsideDown",
    "UIInterfaceOrientationLandscapeLeft",
    "UIInterfaceOrientationLandscapeRight",
]


def load_plist(path: Path) -> dict:
    with open(path, "rb") as f:
        return plistlib.load(f)


def save_plist(path: Path, data: dict) -> None:
    with open(path, "wb") as f:
        plistlib.dump(data, f)


def main() -> None:
    app = Path(sys.argv[1])
    app_id = os.environ["APP_ID"]
    widgets_id = os.environ["WIDGETS_ID"]
    appex_map_path = Path(os.environ["APPEX_MAP"])

    main_plist = app / "Info.plist"
    main = load_plist(main_plist)
    old_main = main.get("CFBundleIdentifier", "")
    main["CFBundleIdentifier"] = app_id
    if "UISupportedInterfaceOrientations" in main:
        main["UISupportedInterfaceOrientations~ipad"] = ALL_ORIENTATIONS
    save_plist(main_plist, main)
    print(
        f"app: {old_main} -> {app_id} "
        f"(version {main.get('CFBundleShortVersionString')}, "
        f"build {main.get('CFBundleVersion')})"
    )

    lines = []
    for appex in sorted(app.rglob("*.appex")):
        plist_path = appex / "Info.plist"
        if not plist_path.exists():
            continue
        data = load_plist(plist_path)
        old_id = data.get("CFBundleIdentifier", "")
        if "widget" in f"{appex.name} {old_id}".lower():
            new_id, kind = widgets_id, "widgets"
        elif old_main and old_id.startswith(old_main):
            new_id, kind = app_id + old_id[len(old_main):], "app"
        else:
            new_id, kind = old_id, "app"
        data["CFBundleIdentifier"] = new_id
        save_plist(plist_path, data)
        lines.append(f"{appex}\t{kind}")
        print(f"appex {appex.name}: {old_id} -> {new_id} ({kind})")

    appex_map_path.write_text(
        "\n".join(lines) + ("\n" if lines else ""), encoding="utf-8"
    )


if __name__ == "__main__":
    main()
