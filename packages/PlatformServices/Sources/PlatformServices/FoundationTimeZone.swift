import Foundation

/// Time zone names that Foundation takes for a `DateFormatter` on Windows.
///
/// `TimeZone(identifier:)` takes every name of the IANA database, but a `DateFormatter` whose `timeZone` has one of the names below
/// stops the program with `0xc000001d` (an illegal instruction inside Foundation) the first time it makes a string, and a formatter that
/// only follows the zone of the process shows Greenwich time. Measured with Swift 6.4.4 on Windows: 117 of the 449 names that the
/// zone tables of Windows and `TimeZone.knownTimeZoneIdentifiers` give, among them `Asia/Kolkata`, `Europe/Kyiv`, `Asia/Ho_Chi_Minh`,
/// `America/Detroit`, `Australia/Melbourne`, `America/Mazatlan` and `Etc/UTC`, which is what the "UTC" zone of Windows becomes.
/// Each name here maps to a name that works and has the same offsets from 2026 on: the older name of the same zone where there is one,
/// else the zone of the same region that is closest in its past. Two things are not the same: `Antarctica/Troll` (UTC+2 in summer, no
/// other zone has that) goes to `Europe/Lisbon` and is an hour off in summer; and about ten names differ before 2026 by months or years
/// (`America/Mazatlan` before 2022, `America/Whitehorse` and `America/Dawson` before 2020, `Asia/Qyzylorda` before 2024,
/// `Europe/Volgograd` 2018 to 2020), so a message from then can show an hour off while the zone of the process is one of them.
/// Only what a `TimeZone` of the process, a formatter or a calendar gets is changed: this is not a name for storing or for a server.
/// `FoundationTimeZoneTests` makes strings with every name in a child process.
public enum FoundationTimeZone {
    public static func usableIdentifier(_ identifier: String) -> String {
        replacements[identifier] ?? identifier
    }

    public static func zone(identifier: String) -> TimeZone? {
        TimeZone(identifier: usableIdentifier(identifier))
    }

    public static func usable(_ zone: TimeZone) -> TimeZone {
        replacements[zone.identifier].flatMap { TimeZone(identifier: $0) } ?? zone
    }

    public static let replacements: [String: String] = [
        "Africa/Asmara": "Africa/Addis_Ababa",
        "Africa/Ceuta": "Europe/Oslo",
        "America/Argentina/Buenos_Aires": "America/Buenos_Aires",
        "America/Argentina/Catamarca": "America/Buenos_Aires",
        "America/Argentina/Cordoba": "America/Buenos_Aires",
        "America/Argentina/Jujuy": "America/Buenos_Aires",
        "America/Argentina/La_Rioja": "America/Buenos_Aires",
        "America/Argentina/Mendoza": "America/Buenos_Aires",
        "America/Argentina/Rio_Gallegos": "America/Buenos_Aires",
        "America/Argentina/Salta": "America/Buenos_Aires",
        "America/Argentina/San_Juan": "America/Buenos_Aires",
        "America/Argentina/San_Luis": "America/Buenos_Aires",
        "America/Argentina/Tucuman": "America/Buenos_Aires",
        "America/Argentina/Ushuaia": "America/Buenos_Aires",
        "America/Atikokan": "America/Panama",
        "America/Bahia_Banderas": "America/Mexico_City",
        "America/Belem": "America/Fortaleza",
        "America/Boa_Vista": "America/Manaus",
        "America/Boise": "America/Denver",
        "America/Cambridge_Bay": "America/Denver",
        "America/Campo_Grande": "America/Cuiaba",
        "America/Ciudad_Juarez": "America/Denver",
        "America/Coyhaique": "America/Punta_Arenas",
        "America/Creston": "America/Phoenix",
        "America/Dawson": "America/Phoenix",
        "America/Detroit": "America/New_York",
        "America/Eirunepe": "America/Rio_Branco",
        "America/Fort_Nelson": "America/Phoenix",
        "America/Glace_Bay": "America/Halifax",
        "America/Goose_Bay": "America/Halifax",
        "America/Indiana/Indianapolis": "America/Indianapolis",
        "America/Indiana/Knox": "America/Chicago",
        "America/Indiana/Marengo": "America/Indianapolis",
        "America/Indiana/Petersburg": "America/Indianapolis",
        "America/Indiana/Tell_City": "America/Chicago",
        "America/Indiana/Vevay": "America/Indianapolis",
        "America/Indiana/Vincennes": "America/Indianapolis",
        "America/Indiana/Winamac": "America/Indianapolis",
        "America/Inuvik": "America/Edmonton",
        "America/Iqaluit": "America/Toronto",
        "America/Juneau": "America/Anchorage",
        "America/Kentucky/Louisville": "America/New_York",
        "America/Kentucky/Monticello": "America/New_York",
        "America/Maceio": "America/Fortaleza",
        "America/Mazatlan": "America/Phoenix",
        "America/Menominee": "America/Chicago",
        "America/Merida": "America/Mexico_City",
        "America/Metlakatla": "America/Anchorage",
        "America/Moncton": "America/Halifax",
        "America/Monterrey": "America/Mexico_City",
        "America/Montreal": "America/Toronto",
        "America/Nipigon": "America/Toronto",
        "America/Nome": "America/Anchorage",
        "America/North_Dakota/Beulah": "America/Chicago",
        "America/North_Dakota/Center": "America/Chicago",
        "America/North_Dakota/New_Salem": "America/Chicago",
        "America/Nuuk": "America/Godthab",
        "America/Pangnirtung": "America/Toronto",
        "America/Porto_Velho": "America/Manaus",
        "America/Rainy_River": "America/Winnipeg",
        "America/Rankin_Inlet": "America/Chicago",
        "America/Recife": "America/Fortaleza",
        "America/Resolute": "America/Chicago",
        "America/Santa_Isabel": "America/Tijuana",
        "America/Santarem": "America/Fortaleza",
        "America/Shiprock": "America/Denver",
        "America/Sitka": "America/Anchorage",
        "America/Swift_Current": "America/Regina",
        "America/Thunder_Bay": "America/Toronto",
        "America/Whitehorse": "America/Phoenix",
        "America/Yakutat": "America/Anchorage",
        "America/Yellowknife": "America/Edmonton",
        "Antarctica/South_Pole": "Pacific/Auckland",
        "Antarctica/Troll": "Europe/Lisbon",
        "Asia/Anadyr": "Asia/Kamchatka",
        "Asia/Aqtau": "Asia/Oral",
        "Asia/Aqtobe": "Asia/Yekaterinburg",
        "Asia/Atyrau": "Asia/Ashgabat",
        "Asia/Choibalsan": "Asia/Ulaanbaatar",
        "Asia/Chongqing": "Asia/Shanghai",
        "Asia/Gaza": "Asia/Hebron",
        "Asia/Harbin": "Asia/Shanghai",
        "Asia/Ho_Chi_Minh": "Asia/Saigon",
        "Asia/Kashgar": "Asia/Urumqi",
        "Asia/Kathmandu": "Asia/Katmandu",
        "Asia/Khandyga": "Asia/Yakutsk",
        "Asia/Kolkata": "Asia/Calcutta",
        "Asia/Kuching": "Asia/Singapore",
        "Asia/Nicosia": "Europe/Athens",
        "Asia/Novokuznetsk": "Asia/Krasnoyarsk",
        "Asia/Pontianak": "Asia/Jakarta",
        "Asia/Qostanay": "Asia/Almaty",
        "Asia/Qyzylorda": "Asia/Yekaterinburg",
        "Asia/Samarkand": "Asia/Ashgabat",
        "Asia/Ust-Nera": "Asia/Vladivostok",
        "Asia/Yangon": "Asia/Rangoon",
        "Atlantic/Faroe": "Atlantic/Canary",
        "Atlantic/Madeira": "Europe/Lisbon",
        "Australia/Broken_Hill": "Australia/Adelaide",
        "Australia/Currie": "Australia/Hobart",
        "Australia/Lindeman": "Australia/Brisbane",
        "Australia/Melbourne": "Australia/Sydney",
        "Etc/UCT": "GMT",
        "Etc/UTC": "GMT",
        "Etc/Zulu": "GMT",
        "Europe/Busingen": "Europe/Zurich",
        "Europe/Kirov": "Europe/Moscow",
        "Europe/Kyiv": "Europe/Kiev",
        "Europe/Ulyanovsk": "Europe/Astrakhan",
        "Europe/Uzhgorod": "Europe/Kiev",
        "Europe/Volgograd": "Europe/Moscow",
        "Europe/Zaporozhye": "Europe/Kiev",
        "Pacific/Chuuk": "Pacific/Truk",
        "Pacific/Kanton": "Pacific/Enderbury",
        "Pacific/Kosrae": "Pacific/Efate",
        "Pacific/Kwajalein": "Pacific/Majuro",
        "Pacific/Pohnpei": "Pacific/Ponape",
    ]
}
