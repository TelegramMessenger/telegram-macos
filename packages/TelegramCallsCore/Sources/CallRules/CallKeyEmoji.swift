import Foundation

private let keyEmoji = """
😉 😍 😛 😭 😱 😡 😎 😴 😵 😈 😬 😇 😏 👮 👷 💂 👶 👨 👩 👴 👵 😻 😽 🙀 👺 🙈 🙉 🙊 💀 👽 💩 🔥 💥 💤 👂 👀 👃
👅 👄 👍 👎 👌 👊 ✌️ ✋️ 👐 👆 👇 👉 👈 🙏 👏 💪 🚶 🏃 💃 👫 👪 👬 👭 💅 🎩 👑 👒 👟 👞 👠 👕 👗 👖 👙 👜 👓 🎀
💄 💛 💙 💜 💚 💍 💎 🐶 🐺 🐱 🐭 🐹 🐰 🐸 🐯 🐨 🐻 🐷 🐮 🐗 🐴 🐑 🐘 🐼 🐧 🐥 🐔 🐍 🐢 🐛 🐝 🐜 🐞 🐌 🐙 🐚 🐟
🐬 🐋 🐐 🐊 🐫 🍀 🌹 🌻 🍁 🌾 🍄 🌵 🌴 🌳 🌞 🌚 🌙 🌎 🌋 ⚡️ ☔️ ❄️ ⛄️ 🌀 🌈 🌊 🎓 🎆 🎃 👻 🎅 🎄 🎁 🎈 🔮 🎥 📷
💿 💻 ☎️ 📡 📺 📻 🔉 🔔 ⏳ ⏰ ⌚️ 🔒 🔑 🔎 💡 🔦 🔌 🔋 🚿 🚽 🔧 🔨 🚪 🚬 💣 🔫 🔪 💊 💉 💰 💵 💳 ✉️ 📫 📦 📅 📁
✂️ 📌 📎 ✒️ ✏️ 📐 📚 🔬 🔭 🎨 🎬 🎤 🎧 🎵 🎹 🎻 🎺 🎸 👾 🎮 🃏 🎲 🎯 🏈 🏀 ⚽️ ⚾️ 🎾 🎱 🏉 🎳 🏁 🏇 🏆 🏊 🏄 ☕️
🍼 🍺 🍷 🍴 🍕 🍔 🍟 🍗 🍱 🍚 🍜 🍡 🍳 🍞 🍩 🍦 🎂 🍰 🍪 🍫 🍭 🍯 🍎 🍏 🍊 🍋 🍒 🍇 🍉 🍓 🍑 🍌 🍐 🍍 🍆 🍅 🌽
🏡 🏥 🏦 ⛪️ 🏰 ⛺️ 🏭 🗻 🗽 🎠 🎡 ⛲️ 🎢 🚢 🚤 ⚓️ 🚀 ✈️ 🚁 🚂 🚋 🚎 🚌 🚙 🚗 🚕 🚛 🚨 🚔 🚒 🚑 🚲 🚠 🚜 🚦 ⚠️ 🚧
⛽️ 🎰 🗿 🎪 🎭 🇯🇵 🇰🇷 🇩🇪 🇨🇳 🇺🇸 🇫🇷 🇪🇸 🇮🇹 🇷🇺 🇬🇧 1️⃣ 2️⃣ 3️⃣ 4️⃣ 5️⃣ 6️⃣ 7️⃣ 8️⃣ 9️⃣ 0️⃣ 🔟 ❗️ ❓ ♥️ ♦️ 💯 🔗 🔱 🔴 🔵 🔶 🔷
""".split { $0 == " " || $0 == "\n" }.map(String.init)

public func callKeyEmoji(_ hash: Data) -> [String] {
    let bytes = [UInt8](hash)
    guard bytes.count == 32 else { return [] }
    return stride(from: 0, to: 32, by: 8).map { start in
        let number = bytes[start ..< start + 8].reduce(UInt64(0)) { $0 << 8 | UInt64($1) } & UInt64(Int64.max)
        return keyEmoji[Int(number % UInt64(keyEmoji.count))]
    }
}
