import argparse
import os
from pathlib import Path
import subprocess
import tempfile

from build import ROOT, HERE, UPDATER, declaration, framework_path


parser = argparse.ArgumentParser()
parser.add_argument("--framework", default=os.environ.get("SPARKLE2_FRAMEWORK"))
args = parser.parse_args()
framework = framework_path(args.framework)
source = (ROOT / UPDATER).read_text()
with tempfile.TemporaryDirectory(prefix="update-selection-") as temporary:
    directory = Path(temporary)
    extracted = directory / "Extracted.swift"
    extracted.write_text("import Cocoa\nimport Sparkle\n" + declaration(source, r"^enum UpdateArchitecture \{") + "\n" + declaration(source, r"^@objc private protocol UpdateAppcastFactory") + "\n" + declaration(source, r"^enum UpdateAppcast ") + "\n" + declaration(source, r"^extension SUAppcastItem") + "\n" + declaration(source, r"^func plainUpdateText\("))
    main = directory / "main.swift"
    main.write_text((HERE / "SelectionTests.swift").read_text())
    binary = directory / "SelectionTests"
    subprocess.run(["xcrun", "swiftc", "-D", "DEBUG", "-O", "-module-cache-path", str(directory / "modules"), "-F", str(framework.parent), "-framework", "Sparkle", "-Xlinker", "-rpath", "-Xlinker", str(framework.parent), str(HERE / "Stubs.swift"), str(extracted), str(main), "-o", str(binary)], check=True)
    home = directory / "home"
    home.mkdir()
    subprocess.run([str(binary)], env=dict(os.environ, CFFIXED_USER_HOME=str(home)), check=True)
