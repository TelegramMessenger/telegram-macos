import Foundation

func bundledGrammarsURL() -> URL {
    var root = URL(fileURLWithPath: #filePath)
    for _ in 0 ..< 5 { root.deleteLastPathComponent() }
    return root.appendingPathComponent("submodules/libprisma/libprisma/grammars.dat")
}
