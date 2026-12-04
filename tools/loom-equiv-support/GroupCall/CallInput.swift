struct CallInput {
    struct Peer {
        struct Access {
            var isCreator = false
        }

        var id = 2
        var displayTitle = "Design Sync"
        var groupAccess = Access()
    }

    struct Summary {
        let participantCount: Int
    }

    var isScheduled = false
    var isStream = false
    var isConference = false
    var summaryState: Summary?
    var peer: Peer? = Peer()
    var videoPeers: [Peer] = []
    var initialTimestamp = 0.0
    var now = 0.0
    var title = "Design Sync"
    var speakingNames = ""
}
