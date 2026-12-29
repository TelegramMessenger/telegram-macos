from pathlib import Path
import hashlib, math, os, random, struct, subprocess, sys, tempfile

here = Path(__file__).resolve().parent
pin = "162a2d9e8c59e4fdc740cf9700f9c2bc3fe5e021"
source_path = "packages/LottiePlayer/Sources/LottieFrameStorage/LottieChroma.swift"
source_digest = "b11b7d1133b9c7e89d6d72679c2a04898d3f5317dfc9360951e74dea5f5fe1ec"
expected = "e9454b348195150c030f4015158181295f8803a444411b67c63d49cc4ad8cd86"

def reference():
    override = os.environ.get("CHROMA_SWIFT_REFERENCE")
    if override is not None:
        data = Path(override).read_bytes()
    else:
        data = subprocess.check_output(["git", "-C", str(here.parents[1]), "show", f"{pin}:{source_path}"])
    if hashlib.sha256(data).hexdigest() != source_digest:
        raise ValueError("not the pinned Swift implementation")
    return data

driver = 'import Foundation\nlet input = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))\nlet output = FileHandle.standardOutput\nfor offset in stride(from: 0, to: input.count, by: 8) {\n    var bits: UInt64 = 0\n    for i in 0..<8 { bits |= UInt64(input[offset+i]) << (8*i) }\n    let scale = Double(bitPattern: bits)\n    let bytes = LottieChroma.byteTable(saturation: scale)\n    let wide = LottieChroma(saturation: scale).samples\n    try output.write(contentsOf: Data(bytes))\n    var encoded = Data(capacity: wide.count * 2)\n    for sample in wide {\n        encoded.append(UInt8(truncatingIfNeeded: sample))\n        encoded.append(UInt8(sample >> 8))\n    }\n    try output.write(contentsOf: encoded)\n}\n'

def generate(input_path):
    random.seed(4493)
    bits=set()
    def add(x):
        bits.add(struct.unpack('<Q',struct.pack('<d',x))[0])
    def around(x):
        add(x); add(math.nextafter(x,math.inf));add(math.nextafter(x,-math.inf))
    for x in [0.,-0.,.125,.3,.5,.99,1.,1.2,2.,-1.,-2.,math.inf,-math.inf,math.nan,sys.float_info.max,sys.float_info.min,5e-324]:
        around(x)
    for i in range(-1074,1024,23):
        around(math.ldexp(1.,i));around(-math.ldexp(1.,i))
    for i in range(1200):
        bits.add(random.getrandbits(64));add(random.uniform(-5.,5.))
    for i in range(600):
        sample=random.choice([0,1,63,64,127,32767,32769,65534,65535,random.randrange(65536)])
        bucket=random.randint(1,1023)
        scale=(bucket*64-.5-32768)/(sample-32768)
        if scale>=0: around(scale)
    for i in range(100):
        sample=random.choice([0,1,63,64,127,129,255])
        around((random.randrange(1,255)-.5-128)/(sample-128))
    with open(input_path,'wb') as f:
        for x in sorted(bits): f.write(struct.pack('<Q',x))
    print(len(bits),len(bits)*(65536+256),file=sys.stderr)

def run():
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        (tmp/"LottieChroma.swift").write_bytes(reference())
        (tmp/"main.swift").write_text(driver)
        swiftc = os.environ.get("SWIFTC", "swiftc")
        subprocess.run([swiftc, "-O", "-swift-version", "5", "-package-name", "Telegram",
                        "-module-cache-path", str(tmp/"cache"), str(tmp/"LottieChroma.swift"),
                        str(tmp/"main.swift"), "-o", str(tmp/"swift")],check=True)
        cargo = os.environ.get("CARGO", "cargo")
        subprocess.run([cargo,"build","--manifest-path",str(here/"Cargo.toml"),"--example","compare",
                        "--release","--offline","--target-dir",str(tmp/"target")],check=True)
        corpus = tmp/"input"
        generate(corpus)
        for command, output in [([str(tmp/"swift"), str(corpus)], tmp/"swift.out"),
                                ([str(tmp/"target/release/examples/compare"),str(corpus)], tmp/"rust.out")]:
            with output.open("wb") as f:
                subprocess.run(command,stdout=f,check=True)
        def digest(path):
            checksum = hashlib.sha256()
            with path.open("rb") as stream:
                while block := stream.read(1024 * 1024):
                    checksum.update(block)
            return checksum.hexdigest()
        for path in (tmp / "swift.out", tmp / "rust.out"):
            actual = digest(path)
            if actual != expected:
                raise SystemExit(f"{path.name}: expected SHA-256 {expected}, got {actual}")
        print("271392000 exact table entries, SHA-256:", expected)

if __name__ == "__main__":
    run()
