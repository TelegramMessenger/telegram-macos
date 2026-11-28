struct ContentionResults {
    var recognition = false
    var pdf = false
    var errors: [String] = []
}

func verifyContention(recognition: () throws -> Void, pdf: () throws -> Void) -> ContentionResults {
    var result = ContentionResults()
    do {
        try recognition()
        result.recognition = true
    } catch {
        result.errors.append("recognition: \(error)")
    }
    do {
        try pdf()
        result.pdf = true
    } catch {
        result.errors.append("pdf: \(error)")
    }
    return result
}
