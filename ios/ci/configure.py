"""Generate disposable Bazel build inputs using only upstream public test profiles."""
import json
import plistlib
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path

BUNDLE = "me.xerogram.ios"
UPSTREAM = "ph.telegra.Telegraph"
PROFILE_DAYS = 7
BUILD_WINDOW = timedelta(hours=6)  # Covers the 350-minute workflow timeout.
PROFILE_NAMES = {"Telegram", "BroadcastUpload", "Intents", "NotificationContent",
                 "NotificationService", "Share", "WatchApp", "WatchExtension", "Widget"}


def utc_now():
    # plistlib decodes dates as naive UTC, with whole-second precision.
    return datetime.now(timezone.utc).replace(tzinfo=None, microsecond=0)


def validate_dates(profile, now):
    start, end = profile.get("CreationDate"), profile.get("ExpirationDate")
    if not all(isinstance(d, datetime) and d.tzinfo is None for d in (start, end)):
        raise ValueError("Invalid test profile dates")
    if start > now or end <= now + BUILD_WINDOW:
        raise ValueError("Test profile does not cover the build window")


def decoded(file):
    return plistlib.loads(subprocess.check_output(
        ["openssl", "smime", "-verify", "-noverify", "-inform", "der", "-in", file],
        stderr=subprocess.DEVNULL, timeout=20))


def configure(root):
    source = root / 'build-system'
    config = json.loads((source / 'appstore-configuration.json').read_text())
    config.update(bundle_id=BUNDLE, app_specific_url_scheme='xg', is_internal_build="false",
                  is_appstore_build="false", appstore_id="0", enable_siri=False,
                  enable_icloud=False, premium_iap_product_id="")
    output = root / 'build-input'
    output.mkdir(exist_ok=True)
    (output / 'config.json').write_text(json.dumps(config))
    fake = source / 'fake-codesigning'
    templates = sorted((fake / 'profiles').glob('*.mobileprovision'))
    if {p.stem for p in templates} != PROFILE_NAMES:
        raise ValueError("Incomplete test profiles")
    signing = output / 'signing'
    profiles = signing / 'profiles'
    profiles.mkdir(parents=True, exist_ok=True)
    shutil.copytree(fake / 'certs', signing / 'certs', dirs_exist_ok=True)
    with tempfile.TemporaryDirectory() as work:
        cert = Path(work) / 'test.pem'
        args = ['openssl', 'pkcs12', '-in', fake / 'certs/SelfSigned.p12', '-nodes',
                '-passin', 'pass:', '-out', cert]
        if subprocess.run(args, stderr=subprocess.DEVNULL, timeout=20).returncode:
            subprocess.run(args + ['-legacy'], check=True, timeout=20)
        created = utc_now().replace(hour=0, minute=0, second=0)
        for profile in templates:
            old = decoded(profile)
            app_id = old['Entitlements']['application-identifier']
            if not app_id.startswith(config['team_id'] + '.' + UPSTREAM):
                raise ValueError("Unexpected upstream profile")
            old.update(CreationDate=created, ExpirationDate=created + timedelta(days=PROFILE_DAYS),
                       TimeToLive=PROFILE_DAYS)
            xml = plistlib.dumps(old).replace(UPSTREAM.encode(), BUNDLE.encode())
            dest = profiles / profile.name
            subprocess.run(['openssl', 'smime', '-sign', '-nodetach', '-binary',
                            '-signer', cert, '-outform', 'DER', '-out', dest],
                           input=xml, check=True, timeout=20)
            generated = decoded(dest)
            validate_dates(generated, utc_now())
            current = generated['Entitlements']['application-identifier']
            if current != app_id.replace(UPSTREAM, BUNDLE):
                raise ValueError("Test profile does not match bundle")
    if {p.stem for p in profiles.glob('*.mobileprovision')} != PROFILE_NAMES:
        raise ValueError("Incomplete test profiles")


if __name__ == '__main__':
    configure(Path(sys.argv[1]).resolve())
