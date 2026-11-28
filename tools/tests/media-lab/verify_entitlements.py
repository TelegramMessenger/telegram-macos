import plistlib
from pathlib import Path
import sys


def accepted(value):
    return isinstance(value, dict) and set(value) == {"com.apple.security.app-sandbox"} and value["com.apple.security.app-sandbox"] is True


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: verify_entitlements.py SIGNED_SERVICE_ENTITLEMENTS_PLIST")
    if not accepted(plistlib.loads(Path(sys.argv[1]).read_bytes())):
        raise SystemExit("Signed service must have only com.apple.security.app-sandbox=true")
