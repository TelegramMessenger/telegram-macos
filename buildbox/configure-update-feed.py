import os
from pathlib import Path
import plistlib
import re
import sys


def configure(path, channel):
    if not channel:
        return
    if not re.fullmatch(r"[a-z0-9][a-z0-9-]{0,63}", channel) or channel in ("beta", "updates", "stable", "alpha", "release"):
        raise ValueError("TELEGRAM_FEED_CHANNEL must be a separate channel name using lowercase letters, digits and hyphens")
    info = plistlib.loads(path.read_bytes())
    info["SUFeedURL"] = f"https://mac-updates.telegram.org/{channel}/versions.xml"
    info["TelegramDisableUpdateChannel"] = True
    path.write_bytes(plistlib.dumps(info, sort_keys=False))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.stderr.write("usage: configure-update-feed.py <Info.plist>\n")
        sys.exit(2)
    try:
        configure(Path(sys.argv[1]), os.environ.get("TELEGRAM_FEED_CHANNEL", ""))
    except (OSError, ValueError) as error:
        sys.exit(str(error))
