extension FolderEmoticon {
    public var drawable: MenuAnimation {
        switch iconName {
        case "Icon_Sidebar_Personal": return .menu_folder_personal
        case "Icon_Sidebar_Group": return .menu_folder_group
        case "Icon_Sidebar_Channel": return .menu_channel
        case "Icon_Sidebar_AllChats": return .menu_folder_all_chats
        case "Icon_Sidebar_Read": return .menu_folder_read
        case "Icon_Sidebar_Unread": return .menu_folder_unread
        case "Icon_Sidebar_Unmuted": return .menu_unmuted
        case "Icon_Sidebar_Bot": return .menu_folder_bot
        case "Icon_Sidebar_Animal": return .menu_folder_animal
        case "Icon_Sidebar_Book": return .menu_folder_book
        case "Icon_Sidebar_Coin": return .menu_folder_coin
        case "Icon_Sidebar_Flash": return .menu_folder_flash
        case "Icon_Sidebar_Game": return .menu_folder_game
        case "Icon_Sidebar_Home": return .menu_folder_home
        case "Icon_Sidebar_Lamp": return .menu_folder_lamp
        case "Icon_Sidebar_Like": return .menu_folder_like
        case "Icon_Sidebar_Lock": return .menu_folder_lock
        case "Icon_Sidebar_Love": return .menu_folder_love
        case "Icon_Sidebar_Math": return .menu_folder_math
        case "Icon_Sidebar_Music": return .menu_folder_music
        case "Icon_Sidebar_Paint": return .menu_folder_paint
        case "Icon_Sidebar_Plane": return .menu_folder_plane
        case "Icon_Sidebar_Sport": return .menu_folder_sport
        case "Icon_Sidebar_Star": return .menu_folder_star
        case "Icon_Sidebar_Student": return .menu_folder_student
        case "Icon_Sidebar_Telegram": return .menu_folder_telegram
        case "Icon_Sidebar_Work": return .menu_folder_work
        default: return .menu_folder_folder
        }
    }
}
