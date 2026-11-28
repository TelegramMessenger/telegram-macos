import Cocoa
import TGUIKit
import ColorPalette
import TelegramIconsTheme
import InAppSettings

public enum TelegramThemeImage {
    case iconCheck
    case iconSelectionUncheck
    case iconChannelCommentsOverlay
    case iconChannelShare
    case iconChannelViews
    case iconChatInvoice
    case iconChatPinnedMessage
    case iconChatRepliesCount
    case iconCopyCode
    case iconEmptyCloseTips
    case iconEmptyShowTips
    case iconGeneralNext
    case iconGotoBubbleMessage
    case iconInlineBotCopy
    case iconInlineBotProfile
    case iconInlineBotShare
    case iconInlineBotUrl
    case iconLikeMessageButton
    case iconLikeMessageButtonUnlike
    case iconMessageCheckMark1
    case iconMessageCheckmark2
    case iconMessageSentFailed
    case iconPaidMessageStatus
    case iconQuote
    case iconQuoteCollapse
    case iconQuoteExpand
    case iconSuggestPostApprove
    case iconSuggestPostDecline
    case iconSuggestPostEdit
    case iconTonCurrency
    case icons8CircledPlay48
    case iconYouTubePlay
    case iconVimeoPlay
    case iconRegisterAddPhoto
    case iconPremiumLock
    case iconPremiumStickerPack
    case iconPeerPremium
    case iconAffiliateChevron
    case iconStoryRepost
    case iconStoryInputRepost
    case iconFilterBots
    case iconEmojiLock
    case starSmall
    case iconUsernameAvailability
    case iconCommunityHidden
    case iconChatAdmins
    case iconCommunityPendingRequests
    case iconInstantViewFavicon
    case iconMiniAppMembers
    case iconChatActionsActive
    case iconPipClose
    case iconChatNavigationBack
    case iconNavigationBack
    case iconSmallChevronUp
    case iconSmallChevronDown
    case iconExportedInvitationLink
    case iconExportedInvitationExpired
    case iconBusinessLinksAdd
    case textSpeckleNormal
    case iconVideoMessageShadow
    case videoMessagePlaceholder
    case iconNftUnlist
    case iconNftSell
    case iconAuctionPreviewArrow
    case iconSearchMessagesChevron
    case giftRibbon
    case iconAffiliateEarnStars
    case iconAuctionInfoOption1
    case iconAuctionInfoOption2
    case iconAuctionInfoOption3
    case iconChannelFeatureCoverIcon
    case iconChatActionInfo
    case iconChatActions
    case iconChatAttach
    case iconChatListPinned
    case iconCustomEmojiSmall
    case iconGiftThemeUndo
    case iconHorizontalChevron
    case iconMarket
    case iconNFTRadiantBadge
    case iconNFTShare
    case iconNFTTradable
    case iconNFTTransfer
    case iconNFTTransferable
    case iconNFTUnique
    case iconNFTVerification
    case iconNFTWear
    case iconNftAnvil
    case iconOptionCraft
    case iconOptionDiamond
    case iconOptionDice
    case iconSendMessage
    case iconSendViaTon
    case iconStarCurrency
    case iconStarGiftLock
    case iconStarInfoBot
    case iconStarInfoCash
    case iconStarInfoGift
    case iconStarInfoLock
    case iconStarTransactionAnonymous
    case iconStarTransactionPreviewAndroid
    case iconStarTransactionPreviewAppStore
    case iconStarTransactionPreviewFragment
    case iconStarTransactionPreviewPremiumBot
    case iconStarTransactionPreviewUnknown
    case iconStarTransactionRowAndroid
    case iconStarTransactionRowFragment
    case iconStarTransactionRowPaidBroadcast
    case iconStarTransactionRowPremiumBot
    case iconStarTransactionRowStars
    case iconVideoPlayerPause
    case iconVideoPlayerPlay
    case menuCalendarUp
    case menuCashUp
    case menuCocoon
    case menuDelete
    case menuEyeSlash
    case menuHashtagUp
    case iconPremiumPlus
    case starReactionParticle
    case iconPremiumBoardingAI
    case iconPremiumBoardingAds
    case iconPremiumBoardingArticle
    case iconPremiumBoardingBadge
    case iconPremiumBoardingBusiness
    case iconPremiumBoardingChats
    case iconPremiumBoardingEmoji
    case iconPremiumBoardingExpirationDurations
    case iconPremiumBoardingFiles
    case iconPremiumBoardingHighQuality
    case iconPremiumBoardingLastSeen
    case iconPremiumBoardingLinksAndFormatting
    case iconPremiumBoardingLongerCaptions
    case iconPremiumBoardingMessagePrivacy
    case iconPremiumBoardingNoforward
    case iconPremiumBoardingPermanentViewsHistory
    case iconPremiumBoardingPriorityOrder
    case iconPremiumBoardingProfile
    case iconPremiumBoardingReactions
    case iconPremiumBoardingSaveStoriesToGallery
    case iconPremiumBoardingSpeed
    case iconPremiumBoardingStatus
    case iconPremiumBoardingStealthMode
    case iconPremiumBoardingStickers
    case iconPremiumBoardingTag
    case iconPremiumBoardingTodo
    case iconPremiumBoardingTranslations
    case iconPremiumBoardingVoice
    case iconPremiumBoardingX2
    case iconPremiumBusinessAway
    case iconPremiumBusinessBot
    case iconPremiumBusinessFeatureAway
    case iconPremiumBusinessFeatureBot
    case iconPremiumBusinessFeatureGreeting
    case iconPremiumBusinessFeatureHours
    case iconPremiumBusinessFeatureIntro
    case iconPremiumBusinessFeatureLinks
    case iconPremiumBusinessFeatureLocation
    case iconPremiumBusinessFeatureReply
    case iconPremiumBusinessGreeting
    case iconPremiumBusinessHours
    case iconPremiumBusinessIntro
    case iconPremiumBusinessLinks
    case iconPremiumBusinessLocation
    case iconPremiumBusinessQuickReply
    case iconPremiumIphone
    case iconPremiumLimitAccounts
    case iconPremiumLimitChats
    case iconPremiumLimitFile
    case iconPremiumLimitFolders
    case iconPremiumLimitGIF
    case iconPremiumLimitLink
    case iconPremiumLimitPin
    case iconPremiumLimitSticker
    case iconPremiumPeerColors
    case iconPremiumStories
    case iconPremiumWallpapers
    case iconBotAffiliateShield
    case iconBotAffiliateEye
    case iconBotAffiliateThumb
    case iconAffiliateExpand
    case iconAffiliateBadge
    case iconAffiliateLinkSmallBadge
    case iconAffiliatePersonSmall
    case iconBotAffiliateChannel
    case iconBotAffiliateLink
    case iconBotAffiliateStar
    case iconAgeVerification
    case iconChannelGift
    case iconDataUsageAudio
    case iconDataUsageFiles
    case iconDataUsageMessages
    case iconDataUsagePhotos
    case iconDataUsageVideos
    case iconLocationPin
    case iconGiftStars
    case iconLiteModeBlur
    case iconLiteModeEffects
    case iconLiteModeEmoji
    case iconLiteModeEmojiEffects
    case iconLiteModeGifs
    case iconLiteModeMenu
    case iconLiteModeStickers
    case iconLiteModeVideos
    case iconRatingAlert
    case iconRatingCrown
    case iconStarRefund
    case iconStorageClearedCheck
    case iconStoryStealthMode
    case iconStoryStealthModeRewind25
    case iconStoryStealthModeRewind5
    case iconSvgParticleFiles
    case iconSvgParticleMusic
    case iconSvgParticleOther
    case iconSvgParticlePhotos
    case iconSvgParticleVideos
    case iconUserTag
    case iconUserTagMessageBubble
    case iconUserTagMessageContent
    case iconCallStar
    case iconCallStarHighlighted
    case iconChatSearchCancel
    case iconCreatePhoneCall
    case iconEmptySearchResults
    case iconGroupCallInviteLarge
    case iconInviteViaLink
    case iconJoinGroupCall
    case iconNetworkUsage
    case iconPasskeySettings
    case iconPrivacySettingsEmail
    case iconShareStickerPack
    case iconStorageUsage
    case iconStoryShare
    case iconThemeBubble
    case iconThemePreviewDino
    case iconThemePreviewDuck
    case iconAccountAddAccount
    case iconAttachPhoto
    case iconEditorDelete
    case iconGroupBlockBoost
    case iconMediaSensitiveContent
    case iconPeerStorySomeUsers
    case iconPeerStoryContacts
    case iconPeerStoryCloseFriends
    case iconPeerStoryPinned
    case iconColoredGroup
    case iconColoredChannel
    case iconColoredPrivate
    case iconMonoforumToggle
    case iconMonoforumPin
    case iconSidebarAllChats
    case iconNewThreadSmall
    case iconMonoforumLock
    case iconVideoMessageMutedIcon
    case iconAdHide
    case iconAdMore
    case iconBrowserCloseTab
    case iconBusinessChatAway
    case iconBusinessChatGreetings
    case iconBusinessChatQuickReply
    case iconChatLinksToChat
    case iconChatPremiumRequired
    case iconManageBotCode
    case iconManageBotPattern
    case iconNewThreadLarge
    case iconPollSelected
    case iconReactionTagBackground
    case iconReplyUser
    case iconTodoOtherCheck
    case iconUnsupportedBackground
    case iconUnsupportedForeground
    case menuAdd
    case menuLock
    case iconExpandRichText
    case iconMessageActionPanelDelete
    case iconMessageActionPanelForward
    case iconAiRichComposer
    case iconMenuStar
    case iconMenuStarOutline
    case iconRichEditorLatex
    case iconRichEditorLock
    case iconRichMediaGrid
    case iconRichMediaMore
    case iconRichMediaPlus
    case iconRichMediaStack
    case iconRichTextAttach
    case iconRichTextEmoji
    case iconRichTextFormat
    case iconRichTextLink
    case iconRichTextList
    case iconRichTextQuote
    case iconRichTextTable
    case iconSendMessageLarge
    case menuAddAbove
    case menuAddBelow
    case menuAddButton
    case menuAddLeft
    case menuAddRight
    case menuAlignLeft
    case menuAlignRight
    case menuBold
    case menuBulletList
    case menuButtonRow
    case menuCenterHorizontal
    case menuChecklist
    case menuCode
    case menuCopy
    case menuCut
    case menuDeleteCell
    case menuFormula
    case menuHeading
    case menuHeading1
    case menuHeading2
    case menuHeading3
    case menuHeading4
    case menuHeading5
    case menuHeading6
    case menuHighlight
    case menuIndent
    case menuItalic
    case menuLink
    case menuNone
    case menuNumberedList
    case menuOutdent
    case menuPaste
    case menuPullquote
    case menuQuote
    case menuRemoveHighlight
    case menuSelectAll
    case menuSpoiler
    case menuStrikethrough
    case menuTable
    case menuText
    case menuUnderline
    case iconSavedMessagesPremiumTag
    case iconSearchInputTag
    case iconCopyLink
    case iconEmojiTabRecent
    case groupCallShareScreen
    case groupCallShareVideo
    case groupCallStopShareScreen
    case groupCallStopShareVideo
    case iconEntertainments
    case iconGroupCallDecline
    case iconGroupCallInvite
    case iconGroupCallInvited
    case iconGroupCallMessage
    case iconGroupCallPin
    case iconGroupCallRaiseHandSmall
    case iconGroupCallRecordAvatar1
    case iconGroupCallSettings
    case iconGroupCallSettingsSmall
    case iconGroupCallSmallMuted
    case iconGroupCallSmallUnmuted
    case iconGroupCallStatusMuted
    case iconGroupCallStatusScreencast
    case iconGroupCallStatusUnmuted
    case iconGroupCallStatusVideo
    case iconGroupCallUnpin
    case iconGroupCallVideoBoxMuted
    case iconGroupCallVideoBoxUnmuted
    case iconPeerAudioCall
    case iconPeerVideoCall
    case iconVoiceChatHidePeers
    case iconVoiceChatInviteListener
    case iconVoiceChatInviteSpeaker
    case iconVoiceChatPausedVideo
    case iconVoiceChatPinVideo
    case iconVoiceChatTooltipClose
    case iconVoiceChatUnpinVideo
    case iconVoiceChatVideoLimit
    case iconTouchBarSearch
    case iconGlobalSearch
    case iconGlobalSearchChevron
    case iconFilterArchive
    case iconPeerMusicChevron
    case iconCommunityAvatarDropdown
    case iconSearchAd
    case iconRecentLogs
    case iconChannelPromoInfo
    case iconCalendar
    case iconBoostIndicatorSingle
    case iconBoostIndicatorMultiple
    case iconPersonalChannelOff
    case iconChatActionClose
    case iconChatEntertainmentSticker
    case iconInputSuggestPost
    case iconLiveStreamMessageConceal
    case iconLiveStreamMessageReveal
    case iconLiveStreamTopCrown
    case iconPeerMusicWaveform
    case iconRecordVideoMessage
    case iconRecordVoice
    case iconSendMessageSmall
    case iconStoryChevron
    case iconStoryClose
    case iconStoryCloseFriends
    case iconStoryContacts
    case iconStoryDelete
    case iconStoryForwarded
    case iconStoryInlineReaction
    case iconStoryInlineReactionShadow
    case iconStoryLike
    case iconStoryLikeCount
    case iconStoryMore
    case iconStoryMute
    case iconStoryRepostFrom
    case iconStorySelectedContacts
    case iconStoryUnmute
    case iconStoryViewers
    case iconStoryViewersFilter
    case iconStoryViewRepost
    case iconChannelFeatureCover
    case iconSettingsBotCap
    case iconFragmentStarTopUp
    case iconDoubleChevron
    case iconAccountChangeStatus
    case iconAccountSetStatus
    case iconAddFeaturedStickers
    case iconAiInput
    case iconAlertCheckBoxMark
    case iconAppearanceAddTheme
    case iconAppearanceSettings
    case iconAppUpdate
    case iconArchiveAvatar
    case iconAttachCamera
    case iconAttachFile
    case iconAttachLocation
    case iconAttachPoll
    case iconAudioPlayerList
    case iconAuthorHidden
    case iconAutoDeleteCircle
    case iconAvatarScheduled
    case iconBoostBoost
    case iconBoostGift
    case iconBoostInfo
    case iconBoostPrepaid
    case iconBoostTranslation
    case iconBotManagerSettings
    case iconBrowserClose
    case iconCallAcceptWindow
    case iconCallBatteryLow
    case iconCallCameraOff
    case iconCallCancelIcon
    case iconCallDeclineInline
    case iconCallDeclineSmallWindow
    case iconCallDeclineWindow
    case iconCallDeviceSettings
    case iconCallMicroOff
    case iconCallMutedWindow
    case iconCallMuteInline
    case iconCallNavigationHeader
    case iconCallOutgoing
    case iconCallScreenSettings
    case iconCallScreenSharing
    case iconCallUnmutedInline
    case iconCallVideoWindow
    case iconCallWindowClose
    case iconChangeColors
    case iconChangeNumberIntro
    case iconChannelComments
    case iconChannelCommentsBubble
    case iconChannelCommentsNext
    case iconChannelFeatureBackground
    case iconChannelFeatureBackgroundPhoto
    case iconChannelFeatureEmojiPack
    case iconChannelFeatureLink
    case iconChannelFeatureLinkIcon
    case iconChannelFeatureName
    case iconChannelFeatureReaction
    case iconChannelFeatureStatus
    case iconChannelFeatureStories
    case iconChannelFeatureVoiceToText
    case iconChannelIntro
    case iconChannelStatsLikes
    case iconChannelStatsShares
    case iconChatActionEdit
    case iconChatActionEditMessage
    case iconChatActionForwardMessage
    case iconChatActionMenuUpdateChat
    case iconChatActionMute
    case iconChatActionReplyMessage
    case iconChatActionScheduled
    case iconChatActionUnmute
    case iconChatActionUrlPreview
    case iconChatArchive
    case iconChatBanned
    case iconChatDoneCheckbox
    case iconChatGoMessage
    case iconChatInputMessageSuggestion
    case iconChatInputScheduled
    case iconChatIV
    case iconChatListApps
    case iconChatListArrow
    case iconChatListMention
    case iconChatListPollBadge
    case iconChatListSwipingArchive
    case iconChatListSwipingUnarchive
    case iconChatListThumbPlay
    case iconChatMembers
    case iconChatMention
    case iconChatMusicPause
    case iconChatMusicPlay
    case iconChatOverlayRecordingSend
    case iconChatPermissions
    case iconChatPinnedList
    case iconChatSearchFrom
    case iconChatStateSending
    case iconChatSwipingDelete
    case iconChatSwipingMute
    case iconChatSwipingPin
    case iconChatSwipingRead
    case iconChatSwipingUnmute
    case iconChatSwipingUnpin
    case iconChatSwipingUnread
    case iconChatTranslate
    case iconChatUnarchive
    case iconChatUndoAction
    case iconClearChat
    case iconCompactStreamingFetchingCancel
    case iconConfirmAppAccessory
    case iconConfirmDeleteChatAccessory
    case iconConfirmDeleteMessagesAccessory
    case iconConfirmPinAccessory
    case iconCreateChannel
    case iconCreateGroup
    case iconDeletedAccount
    case iconDetailedInfo
    case iconDialogMute
    case iconDialogSendingError
    case iconDropdownArrow
    case iconEditMessageCurrentPhoto
    case iconEditorCrop
    case iconEditorPaint
    case iconEmojiTabCar
    case iconEmojiTabFlag
    case iconEmojiTabFood
    case iconEmojiTabNature
    case iconEmojiTabObjects
    case iconEmojiTabSmiles
    case iconEmojiTabSports
    case iconEmojiTabSymbols
    case iconEmptyChat
    case iconEmptyChatDark
    case iconEmptyChatLight
    case iconEmptyChatStickersAllSets
    case iconEmptyChatStickersMySets
    case iconEmptyChatStickersNone
    case iconEmptyChatStorageClear
    case iconEmptyChatStorageHigh
    case iconEmptyChatStorageMedium
    case iconEmptyChatStorageNoLimit
    case iconEmptyChatSystem
    case iconEmptySharedFiles
    case iconEmptySharedLinks
    case iconEmptySharedMedia
    case iconEmptySharedMusic
    case iconEntertainmentEmoji
    case iconEntertainmentGifs
    case iconEntertainmentSearch
    case iconEntertainmentSearchCancel
    case iconEntertainmentSettings
    case iconEntertainmentStickers
    case iconFastCopyLink
    case iconFastSettingsDark
    case iconFastSettingsLock
    case iconFastSettingsSunny
    case iconFaveStickers
    case iconFilterAdd
    case iconFilterChannels
    case iconFilterCustom
    case iconFilterEdit
    case iconFilterExistingChats
    case iconFilterGroups
    case iconFilterLargeGroups
    case iconFilterMuted
    case iconFilterNewChats
    case iconFilterNonContacts
    case iconFilterPrivateChats
    case iconFilterRead
    case iconFilterSecretChats
    case iconFilterUnmuted
    case iconFilterUnread
    case iconForumClosedTopic
    case iconFragmentNoAds
    case iconGalleryFastSave
    case iconGalleryMore
    case iconGalleryNext
    case iconGalleryPrev
    case iconGalleryRotate
    case iconGalleryShare
    case iconGalleryZoomIn
    case iconGalleryZoomOut
    case iconGifToggle
    case iconGifTrending
    case iconGigagroupInfo
    case iconGradientAdd
    case iconGradientClose
    case iconGradientRotate
    case iconGradientSwap
    case iconGroupInfoAddMember
    case iconGroupStickerNotFound
    case iconInlinePlayerNext
    case iconInlinePlayerRepeat
    case iconInlinePlayerRepeatOne
    case iconInlinePlayerVolumeOff
    case iconInlinePlayerVolumeOn
    case iconInlinePlayerX2
    case iconInlineResultCancel
    case iconInlineVideoSoundOff
    case iconInlineVideoSoundOn
    case iconInputChannelMute
    case iconInputChannelUnmute
    case iconInstalledStickersArchive
    case iconInstalledStickersCustomEmoji
    case iconInstalledStickersDynamicOrder
    case iconInstalledStickersLoop
    case iconInstalledStickersReaction
    case iconInstalledStickersSuggest
    case iconInstalledStickersTrending
    case iconInstantViewBack
    case iconInstantViewCheck
    case iconInstantViewSafari
    case iconLeftSidebarEditFolders
    case iconLikeMessageInside
    case iconLikeMessageInsideEmpty
    case iconLoginCap
    case iconLoginQRCap
    case iconLogoutOptionAddAccount
    case iconLogoutOptionChangePhoneNumber
    case iconLogoutOptionClearCache
    case iconLogoutOptionContactSupport
    case iconLogoutOptionSetPasscode
    case iconMapLocate
    case iconMapPinned
    case iconMediaDownload
    case iconMessageCall
    case iconMessageCallIncoming
    case iconMessageCallOutgoing
    case iconMessageFile
    case iconMoveCaptionDown
    case iconMoveCaptionUp
    case iconMusicPlayerSmallAlbumArtPlaceholder
    case iconMyNotes
    case iconNewChannel
    case iconNewContact
    case iconNewGroup
    case iconNewMessage
    case iconNewSecretChat
    case iconNotificationAdd
    case iconPasscodeLogin
    case iconPassportDriverLicense
    case iconPassportIdCard
    case iconPassportIdCardReverse
    case iconPassportPassport
    case iconPassportSelfie
    case iconPassportSettings
    case iconPeerInfoBalance
    case iconPeerInfoBotUsername
    case iconPeerInfoChannel
    case iconPeerInfoReactions
    case iconPeerInfoStarsBalance
    case iconPeerInfoTonBalance
    case iconPhotoCameraPlus
    case iconPhotoCameraSuggest
    case iconPipMuted
    case iconPipOut
    case iconPipPause
    case iconPipPlay
    case iconPipUnmuted
    case iconPlayListNext
    case iconPlayListOrder
    case iconPlayListRandom
    case iconPlayListRepeat
    case iconPlayListRepeatOne
    case iconPollAddOption
    case iconPollDeleteOption
    case iconPollSelectedIncorrect
    case iconPremiumReactionLock
    case iconPremiumRequiredForward
    case iconPremiumSettings
    case iconPreviewCollage
    case iconPreviewSenderArchive
    case iconPreviewSenderCrop
    case iconPreviewSenderDelete
    case iconPreviewSenderFile
    case iconPreviewSenderPhoto
    case iconPrivacySettingsActiveSessions
    case iconPrivacySettingsAutoDelete
    case iconPrivacySettingsBlocked
    case iconPrivacySettingsTwoStep
    case iconProfileAddMember
    case iconProfileArchive
    case iconProfileBlock
    case iconProfileBoost
    case iconProfileCall
    case iconProfileCallNew
    case iconProfileChannelSign
    case iconProfileChannelStats
    case iconProfileChannelType
    case iconProfileDestruct
    case iconProfileDiscussion
    case iconProfileEditPhoto
    case iconProfileGroupType
    case iconProfileJoinChannel
    case iconProfileLeave
    case iconProfileLinks
    case iconProfileMessage
    case iconProfileMore
    case iconProfileMute
    case iconProfileRecentLog
    case iconProfileRemoved
    case iconProfileReport
    case iconProfileRequests
    case iconProfileSearch
    case iconProfileSecretChat
    case iconProfileShare
    case iconProfileStats
    case iconProfileTopics
    case iconProfileTranslate
    case iconProfileUnblock
    case iconProfileUnmute
    case iconProfileVideoCall
    case iconProfileVoiceChat
    case iconProgressWindowCheck
    case iconProxyEnable
    case iconProxyEnabled
    case iconProxyState
    case iconQuizExplanation
    case iconReactionBadge
    case iconReactionButton
    case iconReactionsAdd
    case iconRecordingVoice
    case iconReplaceMessageMedia
    case iconRepliesChat
    case iconReplyMarkupButton
    case iconResort
    case iconSavedMessages
    case iconSaveEditedMessage
    case iconSearchArrow
    case iconSearchArticles
    case iconSearchChatMessages
    case iconSearchClear
    case iconSearchField
    case iconSearchFilter
    case iconSearchFilterAddPeer
    case iconSearchFilterDownloads
    case iconSearchFilterFiles
    case iconSearchFilterHashtag
    case iconSearchFilterLinks
    case iconSearchFilterMedia
    case iconSearchFilterMusic
    case iconSearchRemoveRecent
    case iconSearchSaved
    case iconSecretAutoremoveMedia
    case iconSecretChatLock
    case iconSecretTimer
    case iconSecureIdAuth
    case iconSecureIdForgotPassword
    case iconSettingsAbout
    case iconSettingsAddPassword
    case iconSettingsAskQuestion
    case iconSettingsBio
    case iconSettingsBusiness
    case iconSettingsFaq
    case iconSettingsFilters
    case iconSettingsGeneral
    case iconSettingsGiftPremium
    case iconSettingsLanguage
    case iconSettingsLogout
    case iconSettingsNotifications
    case iconSettingsNotifyChannels
    case iconSettingsNotifyGroupChats
    case iconSettingsNotifyPrivateChats
    case iconSettingsNotifyReactions
    case iconSettingsNotifyStories
    case iconSettingsProfile
    case iconSettingsProxy
    case iconSettingsSecurity
    case iconSettingsStars
    case iconSettingsStickers
    case iconSettingsStorage
    case iconSettingsStories
    case iconSettingsUpdate
    case iconSettingsWallet
    case iconSlider
    case iconSliderNormal
    case iconStarCurrencyBigSize
    case iconStarOutline
    case iconStarOutlineBigSize
    case iconStoryExpired
    case iconStoryReply
    case iconStoryViewReaction
    case iconStoryViewRead
    case iconStreamingDownload
    case iconTabChatList
    case iconTabContacts
    case iconTabRecentCalls
    case iconTabSettings
    case iconTonBalanceFilled
    case iconTouchId
    case iconTwoStepVerificationCreate
    case iconVerifiedTelegram
    case iconVerifyDialog
    case iconVideoCall
    case iconVideoCompactFetching
    case iconVideoPlayerClose
    case iconVideoPlayerEnterFullScreen
    case iconVideoPlayerExitFullScreen
    case iconVideoPlayerPIPIN
    case iconVideoPlayerPIPOUT
    case iconVideoPlayerRewind15Backward
    case iconVideoPlayerRewind15Forward
    case iconVideoPlayerVolume
    case iconVideoPlayerVolumeOff
    case iconVoiceChatTitle
    case iconWalletPasscodeHidden
    case iconWalletPasscodeVisible
    case iconWalletQR
    case iconWalletReceive
    case iconWalletSend
    case iconWalletSettings
    case iconWalletUpdate
    case iconWidgetPeersBoth
    case iconWidgetPeersFavorite
    case iconWidgetPeersRecent
    case msgEmojiActivities
    case msgEmojiAngry
    case msgEmojiAway
    case msgEmojiBath
    case msgEmojiBusy
    case msgEmojiDislike
    case msgEmojiFood
    case msgEmojiHaha
    case msgEmojiHappy
    case msgEmojiHeart
    case msgEmojiHi2
    case msgEmojiHome
    case msgEmojiLike
    case msgEmojiNeutral
    case msgEmojiOmg
    case msgEmojiParty
    case msgEmojiPremium
    case msgEmojiRecent
    case msgEmojiSad
    case msgEmojiSleep
    case msgEmojiStudy
    case msgEmojiTongue
    case msgEmojiVacation
    case msgEmojiWhat
    case msgEmojiWork
    case premiumBoardingFeatureNext
    case statusIcon
    case iconSharedFolder
    case tabsselectTopGray
    case tabsselectTopSystemcol
    case tabsselectLeftGray
    case tabsselectLeftSystemcol
    case iconForumTabs
    case iconForumList
    case iconFragmentAdsLogo
    case iconBoosterMultiplier
    case iconGiveawayStars
    case iconGiveawayRandom
    case iconBoostGiveaway
    case iconGiftBirthday
    case iconEyeOn
    case iconEyeOff
    case iconBotAffiliate
    case iconPeerInfoVerifyAccounts
    case iconPeerInfoBotStatus
    case iconPeerInfoBotLocation
    case iconPeerInfoBotIntro
    case iconPeerInfoBotCommands
    case iconPeerInfoBotSettings
    case iconPeerInfoPostSuggestion
    case iconAutoTranslate
    case iconContactPhotoChevron
    case iconBirthdaySuggest
    case cocoon120
    case hand120
    case iconOptionLock
    case iconOptionStatistics
    case iconOptionGift
    case iconOptionNoScreenshots
    case iconOptionNoForwarding
    case iconOptionNoSaving
    case iconOptionTelegram
    case iconOptionCash
    case iconOptionGram
    case iconLivePhotoBadge
    case iconGalleryLivePhotoPlay
    case iconGalleryLivePhotoPlaying
}

public struct TelegramThemeHooks {
    public let image: (TelegramThemeImage) -> NSImage
    public let icons: (ColorPalette, Bool) -> TelegramIconsTheme
    public let sendingFrame: (NSColor) -> CGImage
    public let clockMinImage: (NSColor) -> CGImage
    public let chatGroupToggleSelected: (NSColor, NSColor) -> CGImage
    public let chatGroupToggleUnselected: (NSColor, NSColor) -> CGImage
    public let setDefaultTheme: (Window?) -> Void
    public let liteMode: () -> LiteMode
    public let darkAppearance: () -> TelegramPresentationTheme
    public let liveStreamBadgeColor: () -> NSColor

    public init(image: @escaping (TelegramThemeImage) -> NSImage,
                icons: @escaping (ColorPalette, Bool) -> TelegramIconsTheme,
                sendingFrame: @escaping (NSColor) -> CGImage,
                clockMinImage: @escaping (NSColor) -> CGImage,
                chatGroupToggleSelected: @escaping (NSColor, NSColor) -> CGImage,
                chatGroupToggleUnselected: @escaping (NSColor, NSColor) -> CGImage,
                setDefaultTheme: @escaping (Window?) -> Void,
                liteMode: @escaping () -> LiteMode,
                darkAppearance: @escaping () -> TelegramPresentationTheme,
                liveStreamBadgeColor: @escaping () -> NSColor) {
        self.image = { name in
            return TelegramThemeContentImages.resolve(name, image)
        }
        self.icons = icons
        self.sendingFrame = sendingFrame
        self.clockMinImage = clockMinImage
        self.chatGroupToggleSelected = chatGroupToggleSelected
        self.chatGroupToggleUnselected = chatGroupToggleUnselected
        self.setDefaultTheme = setDefaultTheme
        self.liteMode = liteMode
        self.darkAppearance = darkAppearance
        self.liveStreamBadgeColor = liveStreamBadgeColor
    }

    private static var _shared: TelegramThemeHooks?

    public static var themeTransition: ((Window, CGImage, Bool) -> Bool)?

    public static var shared: TelegramThemeHooks {
        guard let value = _shared else {
            fatalError("TelegramThemeHooks.install must be called before the theme is used")
        }
        return value
    }

    public static func install(_ hooks: TelegramThemeHooks) {
        _shared = hooks
    }
}

enum TelegramThemeContentImages {
    static let names: Set<TelegramThemeImage> = [
        .iconStarCurrency,
        .iconStarCurrencyBigSize,
        .iconTonCurrency,
        .iconTonBalanceFilled,
        .iconPeerInfoStarsBalance,
        .iconPeerInfoTonBalance,
        .iconStarTransactionRowStars,
        .iconGiveawayStars,
        .iconAffiliateEarnStars,
        .iconMenuStar
    ]

    private struct Key: Hashable {
        let name: TelegramThemeImage
        let filter: ContentFilter
        let scale: CGFloat
    }

    private static let lock = NSLock()
    private static var cache: [Key: NSImage] = [:]

    static func resolve(_ name: TelegramThemeImage, _ load: (TelegramThemeImage) -> NSImage) -> NSImage {
        let filter = presentation.contentFilter
        guard !filter.isIdentity, names.contains(name) else {
            return load(name)
        }
        let key = Key(name: name, filter: filter, scale: System.backingScale)
        lock.lock()
        if let image = cache[key] {
            lock.unlock()
            return image
        }
        lock.unlock()
        let source = load(name)
        let filtered = apply(filter, to: source, scale: key.scale) ?? source
        lock.lock()
        if cache.count >= 64 {
            cache.removeAll()
        }
        cache[key] = filtered
        lock.unlock()
        return filtered
    }

    private static func apply(_ filter: ContentFilter, to image: NSImage, scale: CGFloat) -> NSImage? {
        let size = image.size
        let width = Int(ceil(size.width * scale))
        let height = Int(ceil(size.height * scale))
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let data = context.data else {
            return nil
        }
        var rect = CGRect(x: 0, y: 0, width: width, height: height)
        guard let source = image.cgImage(forProposedRect: &rect, context: nil, hints: [.ctm: AffineTransform(scale: scale)]) else {
            return nil
        }
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        filter.applyBGRA(data, width: width, height: height, bytesPerRow: context.bytesPerRow)
        guard let result = context.makeImage() else {
            return nil
        }
        return NSImage(cgImage: result, size: size)
    }
}
