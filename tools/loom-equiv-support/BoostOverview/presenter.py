def fixture_sources(repo, source, files, destination):
    presenter = (source / files[0]).read_text()
    subject = (source / files[1]).read_text()

    def section(text, start, *ends):
        first = text.index(start)
        last = len(text)
        for end in ends:
            index = text.find(end, first + len(start))
            if index != -1:
                last = min(last, index)
        return text[first:last]

    code = "import LoomCore\n"
    code += section(subject, "public enum BoostChannelSource", "\nextension ")
    code += section(presenter, "private extension BoostChannelSource", "\nextension ")
    code += """
struct StatusPresenter {
    let boosts: ChannelBoostStatus
    let myStatus: MyBoostStatus?
    let peerId: PeerId
"""
    code += section(presenter, "    var snapshot: Value", "\n        func apply(", "\n    func apply(")
    code += """
}

func fixtureState(context: Context, peer: Peer, boosts: ChannelBoostStatus, myStatus: MyBoostStatus?, infoOnly: Bool, onlyFeatures: Bool, source: BoostChannelSource) -> [String: Value] {
"""
    code += section(presenter, "        let isGroup =", "\n        let session =")
    code += "\n        let session = StatusPresenter(boosts: boosts, myStatus: myStatus, peerId: peer.id)\n        return [\n"
    code += section(presenter, '                "status": session.snapshot,', "\n            ],\n            libraries")
    code += "\n        ]\n}\n"

    destination.mkdir(exist_ok=True)
    result = destination / files[0]
    result.write_text(code)
    return [result]
