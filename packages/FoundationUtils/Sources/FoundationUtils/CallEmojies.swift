import Foundation

private let callEmoji = """
😉 😍 😛 😭 😱 😡 😎 😴 😵 😈 😬 😇 😏 👮 👷 💂 👶 👨 👩 👴 👵 😻 😽 🙀 👺 🙈 🙉 🙊 💀 👽 💩 🔥 💥 💤 👂 👀 👃 👅 👄 👍 👎 👌 👊 ✌️ ✋️ 👐 👆 👇 👉 👈 🙏 👏 💪 🚶 🏃 💃 👫 👪 👬 👭 💅 🎩 👑 👒 👟 👞 👠 👕 👗 👖 👙 👜 👓 🎀 💄 💛 💙 💜 💚 💍 💎 🐶 🐺 🐱 \
🐭 🐹 🐰 🐸 🐯 🐨 🐻 🐷 🐮 🐗 🐴 🐑 🐘 🐼 🐧 🐥 🐔 🐍 🐢 🐛 🐝 🐜 🐞 🐌 🐙 🐚 🐟 🐬 🐋 🐐 🐊 🐫 🍀 🌹 🌻 🍁 🌾 🍄 🌵 🌴 🌳 🌞 🌚 🌙 🌎 🌋 ⚡️ ☔️ ❄️ ⛄️ 🌀 🌈 🌊 🎓 🎆 🎃 👻 🎅 🎄 🎁 🎈 🔮 🎥 📷 💿 💻 ☎️ 📡 📺 📻 🔉 🔔 ⏳ ⏰ ⌚️ 🔒 🔑 🔎 💡 🔦 🔌 🔋 🚿 🚽 \
🔧 🔨 🚪 🚬 💣 🔫 🔪 💊 💉 💰 💵 💳 ✉️ 📫 📦 📅 📁 ✂️ 📌 📎 ✒️ ✏️ 📐 📚 🔬 🔭 🎨 🎬 🎤 🎧 🎵 🎹 🎻 🎺 🎸 👾 🎮 🃏 🎲 🎯 🏈 🏀 ⚽️ ⚾️ 🎾 🎱 🏉 🎳 🏁 🏇 🏆 🏊 🏄 ☕️ 🍼 🍺 🍷 🍴 🍕 🍔 🍟 🍗 🍱 🍚 🍜 🍡 🍳 🍞 🍩 🍦 🎂 🍰 🍪 🍫 🍭 🍯 🍎 🍏 🍊 🍋 🍒 🍇 🍉 🍓 \
🍑 🍌 🍐 🍍 🍆 🍅 🌽 🏡 🏥 🏦 ⛪️ 🏰 ⛺️ 🏭 🗻 🗽 🎠 🎡 ⛲️ 🎢 🚢 🚤 ⚓️ 🚀 ✈️ 🚁 🚂 🚋 🚎 🚌 🚙 🚗 🚕 🚛 🚨 🚔 🚒 🚑 🚲 🚠 🚜 🚦 ⚠️ 🚧 ⛽️ 🎰 🗿 🎪 🎭 🇯🇵 🇰🇷 🇩🇪 🇨🇳 🇺🇸 🇫🇷 🇪🇸 🇮🇹 🇷🇺 🇬🇧 1️⃣ 2️⃣ 3️⃣ 4️⃣ 5️⃣ 6️⃣ 7️⃣ 8️⃣ 9️⃣ 0️⃣ 🔟 ❗️ ❓ ♥️ ♦️ 💯 🔗 🔱 🔴 🔵 🔶 🔷
""".split(separator: " ")

public func callEmojies(_ key: Data) -> String {
    guard key.count == 32 else { return "" }
    let bytes = Array(key)
    return stride(from: 0, to: 32, by: 8).map { start in
        let number = bytes[start ..< start + 8].reduce(0) { $0 << 8 | UInt64($1) } & 0x7FFF_FFFF_FFFF_FFFF
        return callEmoji[Int(number % UInt64(callEmoji.count))]
    }.joined()
}
