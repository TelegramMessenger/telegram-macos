import re
import sys
from pathlib import Path

root = Path(sys.argv[1])
cmake = (root / "submodules/tg_owt/CMakeLists.txt").read_text()
block = re.search(r"set\(common_definitions\n(.*?)\n\)", cmake, re.S).group(1)
defines = [line.strip() if "=" in line else line.strip() + "=1" for line in block.splitlines() if line.strip()]
package = (root / "packages/CallsMediaIsolation/Package.swift").read_text()
declared = re.search(r"let webrtcDefines: KeyValuePairs<String, String> = \[\n(.*?)\n\]", package, re.S).group(1)
swift = ["%s=%s" % pair for pair in re.findall(r'"([A-Z0-9_]+)": "([^"]*)"', declared)]
problems = []
if swift != defines:
    problems.append("Package.swift webrtcDefines differ from tg_owt's common_definitions")
project = (root / "Telegram.xcodeproj/project.pbxproj").read_text()
helper = re.findall(r'"GCC_PREPROCESSOR_DEFINITIONS" = \("\$\(inherited\)", "CALLS_REMOTE_VIDEO_SERVICE=1", (.*?), \);', project)
if len(helper) != 2:
    problems.append("expected the CallsMediaHelper Debug and Release definitions in the project")
for line in helper:
    if re.findall(r'"([^"]+)"', line) != defines:
        problems.append("a CallsMediaHelper configuration's definitions differ from tg_owt's common_definitions")
if problems:
    sys.exit("\n".join(problems))
print(" ".join("-D" + define for define in defines))
