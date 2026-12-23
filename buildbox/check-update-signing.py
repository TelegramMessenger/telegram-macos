import base64
import binascii
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile


def check(tag, info_path, deploy_path):
    if tag not in ("Beta", "Stable"):
        return
    with info_path.open("rb") as file:
        info = plistlib.load(file)
    versions = info_path.parent / "Frameworks/Sparkle.framework/Versions"
    if (versions / "B").is_dir():
        if (versions / "A").exists():
            raise ValueError(f"{versions} contains both Sparkle layouts")
    elif (versions / "A/Resources/Autoupdate.app").is_dir():
        return
    elif not (info.get("SUPublicEDKey") or info.get("SURequireSignedFeed") or
              (info_path.parent.parent / "buildbox/embed-sparkle2.sh").is_file()):
        return
    key = Path(os.environ.get("SPARKLE_ED_KEY_FILE", str(Path.home() / ".credentials/sparkle-ed25519/ed25519_private_seed.txt")))
    if not key.is_file():
        raise ValueError(f"missing Sparkle EdDSA private key at {key}; copy the production key to the CI runner before building {tag}")
    public = info.get("SUPublicEDKey")
    try:
        valid_public = isinstance(public, str) and len(base64.b64decode(public, validate=True)) == 32
    except (ValueError, binascii.Error):
        valid_public = False
    if not valid_public:
        raise ValueError(f"{info_path} must contain SUPublicEDKey as a base64 32-byte EdDSA public key for {tag}")
    signer = Path(__file__).with_name("ed25519-sign.swift")
    with tempfile.TemporaryDirectory(prefix="sparkle-key-check-") as cache:
        result = subprocess.run(["xcrun", "swift", "-module-cache-path", cache, str(signer), "public", str(key)], capture_output=True, text=True)
    if result.returncode:
        raise ValueError(f"cannot read Sparkle EdDSA private key at {key}: {result.stderr.strip()}")
    if result.stdout.strip() != public:
        raise ValueError(f"Sparkle EdDSA private key at {key} does not match SUPublicEDKey in {info_path}")
    implementation = deploy_path / "stable-versions/Utils.swift"
    if not implementation.is_file() or "sparkle-signatures" not in implementation.read_text():
        raise ValueError(f"{deploy_path} cannot sign Sparkle feeds; update deploy before building {tag}")
    generator = deploy_path / "stable-versions/convertToXML.swift"
    if info.get("SURequireFeedBundleIdentifier") is True and (not generator.is_file() or "sparkle:bundleIdentifier" not in generator.read_text()):
        raise ValueError(f"{info_path} requires sparkle:bundleIdentifier in the feed, but {deploy_path} does not write it; update deploy before building {tag}")


def main(arguments):
    if len(arguments) != 3:
        raise ValueError("usage: check-update-signing.py <build tag> <Info.plist> <deploy directory>")
    check(arguments[0], Path(arguments[1]), Path(arguments[2]))


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (OSError, ValueError, plistlib.InvalidFileException) as error:
        sys.exit(f"Update signing preflight failed: {error}")
