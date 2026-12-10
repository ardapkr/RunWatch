"""Prints a SideStore/AltStore source (apps.json) pointing at the nightly release.
Usage: make_source.py <owner/repo> <version> <ipa-size-bytes>"""
import datetime
import json
import sys

repo, version, size = sys.argv[1], sys.argv[2], int(sys.argv[3])
owner = repo.split("/")[0]
base = f"https://github.com/{repo}/releases/download/nightly"
today = datetime.date.today().isoformat()
description = "Running coach for half-marathon training with live heart rate from a BLE band and silent alerts mirrored to the band."
version_entry = {
    "version": version,
    "date": today,
    "localizedDescription": f"Build {version}",
    "downloadURL": f"{base}/RunWatch.ipa",
    "size": size,
    "minOSVersion": "17.0",
}
app = {
    "name": "RunWatch",
    "bundleIdentifier": "io.github.garypiell.runwatch",
    "developerName": owner,
    "subtitle": "Half-marathon coach",
    "localizedDescription": description,
    "iconURL": f"https://raw.githubusercontent.com/{repo}/main/docs/icon.png",
    "tintColor": "#30D158",
    "category": "utilities",
    "versions": [version_entry],
    # Legacy fields for older SideStore/AltStore builds.
    "version": version,
    "versionDate": today,
    "downloadURL": version_entry["downloadURL"],
    "size": size,
    "appPermissions": {
        "entitlements": [],
        "privacy": {
            "NSBluetoothAlwaysUsageDescription": "Live heart rate from your band.",
            "NSLocationWhenInUseUsageDescription": "Distance and pace on outdoor runs.",
            "NSMotionUsageDescription": "Cadence and treadmill distance.",
        },
    },
}
print(json.dumps({
    "name": "RunWatch",
    "identifier": "io.github.garypiell.runwatch.source",
    "sourceURL": f"{base}/apps.json",
    "apps": [app],
    "news": [],
}, indent=2))
