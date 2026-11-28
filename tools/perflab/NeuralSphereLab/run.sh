#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(cd ../../.. && pwd)"
WORK="${NEURAL_SPHERE_LAB_WORK:-${TMPDIR:-/tmp}/neural-sphere-lab}"
mkdir -p "$WORK/Sources/NeuralSphereLab"
cp Sources/main.swift "$WORK/Sources/NeuralSphereLab/main.swift"
git -C "$ROOT" show b9478d049b:packages/NeuralActivityUI/Sources/NeuralActivityUI/ChatNeuralActivityView.swift | sed 's/private static let source = """/static let source = """/' > "$WORK/Sources/NeuralSphereLab/ChatNeuralActivityView.swift"
cat > "$WORK/Package.swift" <<'PACKAGE'
// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "NeuralSphereLab",
    platforms: [.macOS(.v13)],
    targets: [.executableTarget(name: "NeuralSphereLab", path: "Sources/NeuralSphereLab")]
)
PACKAGE
swift build -c release --package-path "$WORK" >&2
exec "$(swift build -c release --package-path "$WORK" --show-bin-path)/NeuralSphereLab" "$@"
