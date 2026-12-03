import argparse
from pathlib import Path
import subprocess


root = Path(__file__).resolve().parents[3]
parser = argparse.ArgumentParser()
parser.add_argument("--scratch-path", type=Path, required=True)
args = parser.parse_args()
scratch = args.scratch_path.resolve()
scratch.mkdir(parents=True, exist_ok=True)
source = (root / "packages/AvatarUI/Sources/AvatarUI/AvatarContentView.swift").read_text()
source = source[source.index("private final class AvatarClipImageEntry"):source.index("public final class AvatarContentView")]
fixture = Path(__file__).with_name("AvatarClipCacheTests.swift").read_text()
(scratch / "main.swift").write_text(fixture.replace("__AVATAR_CACHE__", source))
pressure = (root / "Telegram-Mac/utils/MemoryPressureMonitor.swift").read_text()
assert "purgeAvatarClipImageCache()" in pressure
command = ["swiftc", "-swift-version", "5", "-module-cache-path", str(scratch / "module-cache"), "-o", str(scratch / "avatar-clip-cache-tests"), str(root / "packages/LoomNative/Sources/LoomNative/Graphics/ScopedImageCache.swift"), str(scratch / "main.swift")]
subprocess.run(command, check=True)
raise SystemExit(subprocess.run([str(scratch / "avatar-clip-cache-tests")]).returncode)
