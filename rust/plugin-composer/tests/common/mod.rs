use telegram_plugin_composer::*;

const SIZES: [&str; 10] = ["", "8", "13.25", "19", "nan", "-0", "inf", "1e300", "12e-1", "x"];
const INKS: [&str; 7] = ["#123456", "#111111ff", "#FF00CC00", "#FFffff", "garbage", "", "#00ffCC"];
const PREFIXES: [&str; 10] = ["", "/", "//", "!", "#$", "abc", ":", "\\", ">", ".."];
const WORDS: [&str; 12] =
    ["", "a", "/hi", "//x", "/\u{301}", "/\u{200d}", "\r\n", "👩‍💻", "אב", " \u{200b} ", "\u{2028}", "é"];

struct Random(u32);
impl Random {
    fn draw(&mut self, n: usize) -> usize {
        self.0 = self.0.wrapping_mul(1664525).wrapping_add(1013904223);
        (self.0 >> 8) as usize % n
    }
    fn flag(&mut self) -> bool {
        self.draw(2) == 1
    }
    fn yes(&mut self) -> bool {
        self.draw(10) != 0
    }
    fn ink(&mut self) -> &'static str {
        INKS[self.draw(INKS.len())]
    }
}

fn bits(rgb: Rgb) -> String {
    rgb.0.map(|v| format!("{:x}", v.to_bits())).join(",")
}

pub fn answer(seed: u32) -> String {
    let mut r = Random(seed);
    let fields = [
        if r.flag() { "glass" } else { "" },
        if r.flag() { "monospaced" } else { "" },
        SIZES[r.draw(SIZES.len())],
        r.ink(),
        r.ink(),
        r.ink(),
        PREFIXES[r.draw(PREFIXES.len())],
    ];
    let slot = Slot::parse(&format!("composer:{}", fields.join(";"))).unwrap().unwrap();
    let samples: Vec<_> = (0..r.draw(7)).map(|_| Rgb([r.draw(256) as f64 / 255.; 3])).collect();
    let colors = resolve(&slot, &samples);
    let mut p = Composer::default();
    let active = r.yes().then_some(slot);
    let problem = (active.is_some() && !r.yes()).then_some(Problem::Clipped);
    p.update_slot(active, Frame::default(), problem, false, 0.);
    if r.yes() {
        p.set_target(Some(1), false, 0.);
        if r.yes() {
            p.peer_changed(1, Some(Peer { title: 1, can_send: r.yes(), unread: true }), &Access::default(), 0.);
        }
    }
    let a = Access {
        active: r.yes(),
        runtime: r.yes(),
        allowed: r.yes(),
        background: !r.yes(),
        visible_peer: r.yes(),
        frontmost: r.yes(),
        live_window: false,
    };
    let prefix = if p.prefix().is_some() { fields[6] } else { "" };
    let current = if r.flag() { "" } else { "draft" };
    let text = prefix.repeat(r.draw(3)) + WORDS[r.draw(WORDS.len())];
    let changed = p.set_command_text(&text, current, 0.);
    let now = [0., 0.299, 0.3, 1., f64::NAN, f64::INFINITY, -0., f64::MAX][r.draw(8)];
    let result = match p.submit(&text, Some(&a), now, |_| {}) {
        Submission::Refused => "no".into(),
        Submission::TooLong => "TooLong".into(),
        Submission::Command(s) => format!("command{s}"),
        Submission::Send { text, .. } => format!("send{text}"),
        Submission::HiddenPeer { .. } => "hiddenPeer".into(),
        Submission::Denied(d) => match d {
            Denial::PermissionDenied => "permissionDenied",
            Denial::ConfirmationUnavailable => "confirmationUnavailable",
            Denial::Covered => "Covered",
            Denial::CheckRecipient => "CheckRecipient",
            Denial::RateLimited => "Slow",
        }
        .into(),
    };
    let encoded = result.bytes().map(|b| format!("{b:x}")).collect::<Vec<_>>().join(".");
    format!(
        "{} {} {} {} {} {} {} {} {} {encoded}",
        if slot.glass { "glass" } else { "plain" },
        slot.monospaced,
        slot.size.to_bits(),
        if slot.prefix.is_some() { fields[6] } else { "-" },
        bits(colors.text),
        bits(colors.placeholder),
        bits(colors.accent),
        colors.backdrop,
        changed
    )
}
