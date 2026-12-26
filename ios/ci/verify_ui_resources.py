"""Verify the bundled avatar in the unpacked iOS app before publishing an IPA."""
import json
from pathlib import Path
import subprocess
import sys


def verify(app: Path) -> None:
    # Mirror the framework and main-bundle lookup in ComponentsKitResources.swift.
    for owner in (app / "Frameworks/TelegramUIFramework.framework", app):
        bundle = owner / "XeroGramUIResources.bundle"
        if bundle.is_dir():
            break
    else:
        raise ValueError("Missing XeroGramUIResources.bundle in TelegramUIFramework or the app")

    catalog = bundle / "Assets.car"
    if not catalog.is_file() or not catalog.stat().st_size:
        raise ValueError(f"Missing or empty {catalog}")
    output = subprocess.check_output(
        ["xcrun", "--sdk", "iphoneos", "assetutil", "--info", str(catalog)], timeout=60
    )
    assets = json.loads(output)
    if not isinstance(assets, list) or not any(
        isinstance(entry, dict) and entry.get("Name") == "avatar_placeholder" for entry in assets
    ):
        raise ValueError(f"Missing avatar_placeholder in {catalog}")
    print(f"Verified avatar_placeholder in {catalog}")


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
