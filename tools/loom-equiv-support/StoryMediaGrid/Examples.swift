import LoomCore
@testable import StoryMediaGridFixture

private func storyMediaTiles(picker: Bool) -> [Value] {
    let counts: [Int?] = [nil, 0, 1, 2, 5, 21]
    let durations: [Double?] = [nil, 0.5, 1, 61, 3601, nil]
    return zip(counts, durations).enumerated().map { index, pair in
        let story = EngineStoryItem(media: .init(duration: pair.1), views: pair.0.map(EngineStoryItem.Views.init))
        var fields: [String: Value] = [
            "id": .string("story-\(index)"), "art": "", "views": .string(pair.0.map(String.init) ?? ""),
            "date": .string(stringForFullDate(timestamp: story.timestamp)), "selected": .bool(index == 1),
        ]
        fields.merge(picker ? StoryMediaGrid.pickerFields(story) : StoryMediaGrid.gridFields(story)) { _, new in new }
        return .record(LoomRecord(fields))
    }
}

func storyMediaGridExamples() -> [ScreenExample] {
    let tiles = storyMediaTiles(picker: false)
    return [(true, true, true, false), (false, true, true, false), (true, false, true, false), (true, true, false, true)].map { archive, isMy, standalone, selecting in
        var grid = StoryMediaGrid.header(archive: archive, isMy: isMy, standalone: standalone)
        let rows: [Value] = stride(from: 0, to: tiles.count, by: 3).map { index in
            ["id": .string("row-\(index)"), "width": 300, "height": 100, "items": .list(Array(tiles[index..<index + 3]))]
        }
        grid.merge(["rows": .list(rows), "standalone": .bool(standalone), "block": 300, "radius": 20, "tileWidth": 100, "tileHeight": 100,
                    "selecting": .bool(selecting), "selected": ["story-1": true], "ink": "text", "fill": "card"]) { _, new in new }
        return ScreenExample(name: "\(archive)-\(isMy)-\(standalone)-\(selecting)", functions: ["storyMedia.grid": .record(LoomRecord(grid))])
    }
}

func storyMediaPickerExamples() -> [ScreenExample] {
    [ScreenExample(name: "view-counts-and-durations", functions: ["storySelect.state": ["ready": true, "items": .list(storyMediaTiles(picker: true))]])]
}
