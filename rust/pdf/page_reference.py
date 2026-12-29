import re
import subprocess
from compare import EXE, swift_packages


def reference(work, request, pages=False):
    name = "Pages" if pages else "Fonts"
    body = request.read_text(encoding="utf-8")
    section = body.split(f"### {name} reference", 1)[-1]
    driver = section.split("~~~swift\n", 1)[1].split("\n~~~", 1)[0]
    root = swift_packages(work)
    service = root / "PlatformServices/Sources"
    common = root / "BoundedInflate/Sources"
    document = root / "DocumentXPC/Sources"
    pdf = document / "DocumentPDF"

    def read(path):
        return path.read_text(encoding="utf-8")

    files = [common / "ContentDigest" / (name + ".swift") for name in ("SHA256Digest", "SHA512Digest", "WipedBytes")]
    files += [common / "BoundedInflate/BoundedInflate.swift", common / "PictureCompression/LZWReader.swift"]
    files += sorted((service / "PathRaster").glob("*.swift"))
    files += [service / "PlatformServices/OpenTypeOutlines.swift"]
    if pages:
        files += sorted(pdf.glob("*.swift")) + [common / "PictureCompression/FaxReader.swift"]
    else:
        files += [pdf / f"PDF{name}.swift" for name in
                  ("Budget", "Object", "File", "Filters", "Cipher", "Names", "CompactFont", "TrueType", "Font")]
    source = [read(path) for path in files]
    if not pages:
        source.append(read(pdf / "PDFCanvas.swift").split("typealias PDFBlend")[0])
    source.append(read(service / "PlatformServices/OpenTypeFont.swift").split("public struct OpenTypeFont")[0])
    font = read(service / "PlatformServices/OpenTypeFormulaFont.swift")
    source.append("extension FontBytes {\n" + next(line for line in font.splitlines() if "func text(_ range:" in line) + "\n}")
    source.append(read(root / "Svg/Sources/Svg/SvgFont.swift").split("struct SvgLetterLook")[0])
    source.append(read(document / "DocumentIcons/PortableSVG.swift").split("public enum PortableFonts")[0])
    code = re.sub(r"^import (ContentDigest|BoundedInflate|PictureCompression|PathRaster|PlatformServices|Svg)$",
                  "", "\n".join(source), flags=re.M)
    if pages:
        code = code.replace("private let file: PDFFile\n    private let fonts:", "let file: PDFFile\n    private let fonts:")
        code = code.replace("PDFBudget(PDFBudget.page, isCancelled: isCancelled)", "comparisonBudget(isCancelled)")
    (work / "core.swift").write_text(code, encoding="utf-8")
    (work / "main.swift").write_text(driver, encoding="utf-8")
    exe = work / ("reference" + EXE)
    subprocess.run(["swiftc", "-j", "6", "-O", "-wmo", "core.swift", "main.swift", "-o", exe], cwd=work, check=True)
    return exe
