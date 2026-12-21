import LoomCore

extension LoomParsedSpans {
    func recolored(_ ink: ColorRef) -> LoomParsedSpans {
        var rich = self.rich
        for index in rich.runs.indices {
            if rich.runs[index].color != nil { rich.runs[index].color = ink }
            rich.runs[index].quote?.color = ink
            if rich.runs[index].quote?.secondary != nil { rich.runs[index].quote?.secondary = ink }
            if rich.runs[index].quote?.tertiary != nil { rich.runs[index].quote?.tertiary = ink }
        }
        return LoomParsedSpans(rich)
    }
}
