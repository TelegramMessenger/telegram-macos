use telegram_windows_capture_devices::{
    AudioDevice, AudioFlow, DirectShow, PhysicalCamera, Reference, cameras, endpoints_for_calls, normalized_guid,
    role_timestamp, sample_rate,
};

const TEXT: &[&str] = &[
    "",
    " \t\r\n",
    "@lib;Device",
    "@a;b;  ",
    "@file; Last\u{7f}",
    "@file;\u{301}Hi",
    "@\u{301}file;x",
    "\u{200b}Text\u{200b}",
    "שמש",
    "👩🏿‍🚀",
    "Café",
    "Cafe\u{301}",
    "\0A\r\nB\0",
    "A USB",
    "аудио",
    "\u{a0}Mic \u{a0}",
];
const NAMES: &[&str] = &["Alpha", "Beta", "Gamma", "Studio", "Studio", "Digital sound recording device123456"];
const GUID: &str = "{12345678-ABCD-4321-ACDE-1234567890AB}";
const KEYS: &[&str] = &[
    GUID,
    "{12345678-ABCD-4321-ACDE-1234567890AZ}",
    " {12345678-abcd-4321-acde-1234567890ab} ",
    "{１２３４５６７８-ＡＢＣＤ-4321-ACDE-1234567890AB}",
    "{12345678-abcd-4321-acde-1234567890ab",
    "{12345678-abcd--321-acde-1234567890ab}",
    "{12345678-abcd-4321-acde-1234567890a\u{301}b}",
    "",
];
const PATHS: &[&str] = &[
    "",
    "usb#0",
    "USB#1#{class}",
    r"\\?\USB#7",
    "##?#Other",
    "Virtual",
    "virtual",
    "  ",
    "Café",
    "Cafe\u{301}",
    "#{x}",
];
struct Roll(u64);
impl Roll {
    fn next(&mut self, n: usize) -> usize {
        self.0 = self.0.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
        (self.0 >> 32) as usize % n
    }
    fn pick(&mut self, values: &[&'static str]) -> &'static str {
        values[self.next(values.len())]
    }
}

fn key(i: usize) -> String {
    format!("{{12345678-ABCD-4321-ACDE-1234567890A{i}}}")
}

pub fn contains(a: &str, b: &str) -> bool {
    a.to_ascii_lowercase().contains(&b.to_ascii_lowercase())
}

pub fn answer(seed: u64) -> String {
    let mut r = Roll(seed);
    match seed % 5 {
        0 => {
            let mut words = [
                1500 + r.next(8600),
                r.next(14),
                r.next(7),
                r.next(33),
                r.next(26),
                r.next(62),
                r.next(62),
                r.next(1020),
            ];
            let n = [0, 7, 8, 8, 15, 16, 16, 16, 17][r.next(9)];
            if n == 8 {
                words[3] = r.next(65536)
            }
            let mut data: Vec<_> = words.into_iter().flat_map(|x| (x as u16).to_le_bytes()).collect();
            data.resize(n, 0);
            role_timestamp(&data).to_string()
        }
        1 => {
            let rate = [0u32, 7999, 8000, 44100, 48000, 768000, 768001, u32::MAX, r.next(1000000) as u32][r.next(9)];
            let mut blob = [0u8; 24];
            if r.next(5) != 0 {
                blob[0] = 0x41
            }
            blob[12..16].copy_from_slice(&rate.to_le_bytes());
            let n = r.next(25);
            let name = normalized_guid(r.pick(KEYS)).unwrap_or_default();
            format!("{}|{name}", sample_rate(&blob[..n]).unwrap_or_default())
        }
        2 => {
            let row = AudioDevice {
                friendly_name: Some(r.pick(TEXT)),
                description: Some(r.pick(TEXT)),
                adapter: Some(r.pick(&["", "usb", "HDMI"])),
                ..Default::default()
            };
            row.friendly_name("fallback".into(), &contains)
        }
        3 => audio(&mut r),
        _ => video(&mut r),
    }
}

fn audio(r: &mut Roll) -> String {
    let capture = r.next(2) != 0;
    let count = r.next(8);
    let data: Vec<_> = (0..count)
        .map(|i| {
            (
                key(i),
                [1, 1, 1, 4, 0x10000001][r.next(5)],
                r.pick(NAMES),
                std::array::from_fn::<_, 3, _>(|_| (r.next(3) as u64).to_le_bytes()),
                std::array::from_fn(|_| r.next(3) as u32),
            )
        })
        .collect();
    let rows: Vec<_> = data
        .iter()
        .map(|(key, state, name, roles, levels)| AudioDevice {
            key,
            state: *state,
            friendly_name: Some(name),
            roles: roles.each_ref().map(|b| b.as_slice()),
            levels: *levels,
            ..Default::default()
        })
        .collect();
    let mode = r.next(5);
    let id = format!("{{0.0.{}.00000000}}.{}", u8::from(capture), key(r.next(8)));
    let wave =
        r.pick(&["Alpha", "Studio", "Unknown", "Digital sound recording device ", "Digital sound recording device1"]);
    let list = endpoints_for_calls(
        if capture { AudioFlow::Capture } else { AudioFlow::Render },
        &rows,
        match mode {
            0 => Some(&id),
            1 => Some("坏"),
            _ => None,
        },
        (mode < 4).then_some(wave),
        str::cmp,
        contains,
    );
    let mut fields = vec![list.preferred.map_or("", |i| &list.devices[i].id).to_owned()];
    fields.extend(list.devices.iter().map(|d| format!("{}={}", d.id, d.name)));
    fields.join("|")
}

fn video(r: &mut Roll) -> String {
    let data: Vec<_> = (0..4)
        .map(|i| {
            let key = format!("##?#USB#{i}#{{class}}");
            let instance = format!("USB\\{}", r.next(3));
            let linked = r.next(4);
            let name = r.pick(NAMES);
            let refs = [
                Reference { linked: linked & 1 != 0, friendly_name: Some(name), ..Default::default() },
                Reference { linked: linked & 2 != 0, parameter_name: Some("@lib;Beta"), ..Default::default() },
            ];
            (key, instance, refs)
        })
        .collect();
    let physical: Vec<_> = data
        .iter()
        .map(|(key, instance, references)| PhysicalCamera {
            key,
            instance: Some(instance),
            references,
            ..Default::default()
        })
        .collect();
    let virtuals: Vec<_> = ["A", "B", "C", "D"]
        .into_iter()
        .map(|key| DirectShow { key, friendly_name: Some(r.pick(NAMES)), path: Some(r.pick(PATHS)) })
        .collect();
    cameras(&physical, &virtuals, |a, b| a.name.cmp(&b.name).then_with(|| a.id.cmp(&b.id)))
        .iter()
        .map(|d| format!("{}={}", d.id, d.name))
        .collect::<Vec<_>>()
        .join("|")
}
