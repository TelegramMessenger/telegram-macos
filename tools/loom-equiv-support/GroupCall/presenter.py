def fixture_sources(repo, directory, files, destination):
    source = (directory / "GroupCallLoomLibrary.swift").read_text()

    def between(before, after):
        start = source.index(before) + len(before)
        return source[start:source.index(after, start)]

    record = """import LoomCore

func callRecord(_ state: CallInput) -> Value {
    let isScheduled = state.isScheduled
    let hasMainVideo = !state.videoPeers.isEmpty
    let now = state.now
"""
    record += between("let hasMainVideo = !mainMembers.isEmpty\n", "        let pinnedEndpoint")
    record += "        let noStream =" + between("        let noStream =", "        let cantUnmute")
    record += """
    let tiles: [Value] = state.videoPeers.enumerated().map { index, peer in
        let item = (member: (peer: peer, accountPeerId: 1), endpoint: String(index))
"""
    record += between("let isPaused = item.member.isVideoPaused(item.endpoint) && !selfPresentation\n", "            let mutedByYou")
    record += """        return .record([
            "key": .string(item.endpoint), "endpoint": .string(item.endpoint),
            "x": .int(index * 140), "y": 0, "w": 140, "h": 160,
"""
    record += between('"peerId": .string("\\(item.member.peer.id.toInt64())"),\n', '                "isMuted"')
    record += """        ])
    }
    return .record([
"""
    record += '            "ready":' + between('            "ready":', '            "isRecording"')
    record += source[source.index('            "isStream": .bool(state.isStream)'):source.index('            "scheduleLate":')]
    record += '            "noStream":' + between('            "noStream":', '            "mode":')
    record += """
        "hasMainVideo": .bool(hasMainVideo), "videoTiles": .list(tiles), "videoAreaHeight": 160,
        "mode": state.isStream || hasMainVideo ? "video" : "voice", "captionText": "", "controlsTooltip": "",
        "networkState": "connected", "presentingPeerName": "", "members": [], "messages": [],
        "scheduleDateText": "", "scheduleTimerText": "", "blobState": "muted", "isMuted": true
    ])
}
"""
    record = record.replace('.string(speakingNames)', '.string(state.speakingNames)')
    destination.mkdir(exist_ok=True)
    path = destination / "GroupCallRecord.swift"
    path.write_text(record)
    return [path, directory / "Strings+GroupCallScreenUI.swift"]
