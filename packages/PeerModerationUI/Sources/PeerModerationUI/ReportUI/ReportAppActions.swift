import FeatureNavigation
import SwiftSignalKit
import TelegramContext

public enum ReportAppActions {
    public static func install() {
        AppActions.register(.featureParticipantModerationMenuItems) { channelParticipantModerationMenuItems(context: $0, channel: $1.0, member: $1.1, participant: $1.2) }
        AppActions.register(.featureParticipantPromoteMenuItems) { channelParticipantPromoteMenuItems(context: $0, channel: $1.0, member: $1.1) }
        AppActions.register(.featureReportContent) { context, input in
            reportComplicated(context: context, subject: input.0, title: input.1)
        }
        AppActions.register(.featureReportPhoto) { reportPhoto(context: $0, peerId: $1.0, photoId: $1.1, window: $1.2) }
        AppActions.register(.featureReportAd) { reportAd(context: $0, window: $1.0, opaqueId: $1.1, accepted: $1.2) }
    }
}
