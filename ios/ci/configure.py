"""Generate disposable Bazel build inputs using only upstream public test profiles."""
import json
import plistlib
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

BUNDLE = "me.xerogram.ios"
UPSTREAM = "ph.telegra.Telegraph"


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
        for profile in sorted((fake / 'profiles').glob('*.mobileprovision')):
            old = decoded(profile)
            app_id = old['Entitlements']['application-identifier']
            if not app_id.startswith(config['team_id'] + '.' + UPSTREAM):
                raise ValueError("Unexpected upstream profile")
            xml = plistlib.dumps(old).replace(UPSTREAM.encode(), BUNDLE.encode())
            dest = profiles / profile.name
            subprocess.run(['openssl', 'smime', '-sign', '-nodetach', '-binary',
                            '-signer', cert, '-outform', 'DER', '-out', dest],
                           input=xml, check=True, timeout=20)
            current = decoded(dest)['Entitlements']['application-identifier']
            if current != app_id.replace(UPSTREAM, BUNDLE):
                raise ValueError("Test profile does not match bundle")
    if len(list(profiles.glob('*.mobileprovision'))) != 9 or not (profiles / 'Telegram.mobileprovision').is_file():
        raise ValueError("Incomplete test profiles")


if __name__ == '__main__':
    configure(Path(sys.argv[1]).resolve())
