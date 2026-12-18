"""Check resolved Xcode settings or the bundle identities of an archived app."""

import argparse
import json
from pathlib import Path
import plistlib
import sys


def verify_prefix(app, nested, kind="Widget"):
    if not app or not nested.startswith(f"{app}.") or nested == f"{app}.":
        sys.exit(f"{kind} bundle ID {nested!r} must start with {app!r} followed by a period and a suffix.")
    print(f"App {app}, {kind.lower()} {nested}")


def verify_settings():
    targets = {target["target"]: target["buildSettings"] for target in json.load(sys.stdin)}
    app = targets["Luma"]
    widget = targets["LumaWidgetsExtension"]
    verify_prefix(app["PRODUCT_BUNDLE_IDENTIFIER"], widget["PRODUCT_BUNDLE_IDENTIFIER"])
    for key in ("DEVELOPMENT_TEAM", "LUMA_APP_GROUP_IDENTIFIER"):
        if not app.get(key) or app[key] != widget.get(key):
            sys.exit(f"App and widget must agree on {key}: {app.get(key)!r}, {widget.get(key)!r}")
        print(f"{key} matches: {app[key]}")


def verify_archive(app_path):
    with (app_path / "Info.plist").open("rb") as app_file:
        app = plistlib.load(app_file)
    with (app_path / "PlugIns/LumaWidgetsExtension.appex/Info.plist").open("rb") as widget_file:
        widget = plistlib.load(widget_file)
    verify_prefix(app["CFBundleIdentifier"], widget["CFBundleIdentifier"])
    for key in ("CFBundleShortVersionString", "CFBundleVersion", "LumaAppGroupIdentifier"):
        if not app.get(key) or app[key] != widget.get(key):
            sys.exit(f"App and widget must agree on {key}: {app.get(key)!r}, {widget.get(key)!r}")
        print(f"{key} matches: {app[key]}")
    with (app_path / "Watch/LumaWatch.app/Info.plist").open("rb") as watch_file:
        watch = plistlib.load(watch_file)
    verify_prefix(app["CFBundleIdentifier"], watch["CFBundleIdentifier"], "Watch app")
    if watch.get("WKCompanionAppBundleIdentifier") != app["CFBundleIdentifier"]:
        sys.exit(f"Watch companion ID {watch.get('WKCompanionAppBundleIdentifier')!r} is not the app's ID.")
    for key in ("CFBundleShortVersionString", "CFBundleVersion"):
        if app.get(key) != watch.get(key):
            sys.exit(f"App and watch app must agree on {key}: {app.get(key)!r}, {watch.get(key)!r}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--settings", action="store_true", help="Read xcodebuild -showBuildSettings -json from stdin.")
    mode.add_argument("--archive-app", type=Path, help="Path to Luma.app in an xcarchive.")
    args = parser.parse_args()
    if args.settings:
        verify_settings()
    else:
        verify_archive(args.archive_app)
