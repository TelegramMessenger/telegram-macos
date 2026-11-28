import Foundation
import DocumentServer

if CommandLine.arguments.dropFirst() == ["--resource-check"] {
    guard let resources = Bundle.main.resourceURL,
          FileManager.default.fileExists(atPath: resources.appendingPathComponent("SwiftMath_SwiftMath.bundle").path),
          #available(macOS 12.0, *),
          let result = DocumentParser.importPreparedMarkdown(data: Data("A \\(x_2\\) formula".utf8)),
          result.formulas.first?.raster?.isValid == true else {
        fputs("Packaged formula resource check failed\n", stderr)
        exit(1)
    }
    print("Packaged formula resources loaded from \(resources.path)")
    exit(0)
}

DocumentService.run()
