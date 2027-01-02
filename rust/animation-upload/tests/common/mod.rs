use std::fmt::Write;
use telegram_animation_upload::*;
use telegram_characters::canonical;

const NAMES: [&str; 5] = ["a", "b", "K", "x", "y"];
const HINTS: [&str; 12] = [
    "a.tgs.gz",
    "b.bin",
    "K.tgs",
    "x.tgs\u{301}",
    "y.tgs\u{200d}",
    "\r\na.tgs\r\n",
    "אב.bin",
    "👩‍💻.tgs",
    "x\u{600}.bin",
    "",
    "y.bin",
    "K.tgs.gz",
];
const UNICODE_NAMES: [&str; 5] = ["e\u{301}", "é", "f", "K", "K"];
const UNICODE_HINTS: [&str; 12] = [
    "é.tgs.gz",
    "e\u{301}.bin",
    "K.tgs",
    "f.tgs\u{301}",
    "f.tgs\u{200d}",
    "\r\né.tgs\r\n",
    "אב.bin",
    "👩‍💻.tgs",
    "e\u{600}.bin",
    "",
    "f.bin",
    "K.tgs.gz",
];
const TIMES: [f64; 7] = [-0., f64::NAN, f64::INFINITY, f64::NEG_INFINITY, f64::MAX, 2., 10.];

#[derive(Default)]
struct Fake {
    state: u32,
    scans: usize,
    fail: usize,
    trace: String,
    trace_logs: bool,
    hints: &'static [&'static str],
    initial: Vec<(i32, usize, usize, i64, u8)>,
    sent: Option<u8>,
    wait: usize,
    serial: i32,
    data: [u8; 1],
}

impl Fake {
    fn draw(&mut self, n: usize) -> usize {
        self.state = self.state.wrapping_mul(1664525).wrapping_add(1013904223);
        (self.state >> 8) as usize % n
    }
}

impl Channel for Fake {
    fn scan(&mut self, from: i32) -> Option<Window> {
        self.scans += 1;
        write!(self.trace, "r{from},").unwrap();
        if self.scans == self.fail {
            return None;
        }
        let mut window = Window::default();
        if self.scans == 1 || from < 100 {
            for (source, &(id, hint, caption, size, _)) in self.initial.iter().enumerate() {
                window.documents.push(Document {
                    source,
                    message_id: id,
                    file_name: Some(self.hints[hint].into()),
                    caption: self.hints[caption].into(),
                    size,
                });
            }
            if self.sent.is_some() {
                if self.wait > 0 {
                    self.wait -= 1
                } else {
                    window.documents.push(Document {
                        source: self.initial.len(),
                        message_id: 30 + self.serial,
                        file_name: None,
                        caption: String::new(),
                        size: 1,
                    });
                }
            }
            window.message_ids = window.documents.iter().map(|d| d.message_id).collect();
        }
        Some(window)
    }

    fn download(&mut self, doc: &Document) -> Option<&[u8]> {
        let id = doc.message_id;
        write!(self.trace, "d{id},").unwrap();
        self.data[0] = if id >= 30 {
            self.sent?
        } else {
            let byte = self.initial[doc.source].4;
            if byte == 5 && self.scans == 1 {
                return None;
            }
            byte % 5
        };
        Some(&self.data)
    }

    fn send(&mut self, name: &str, bytes: &[u8]) -> SendResult {
        write!(self.trace, "s{name}").unwrap();
        self.serial += 1;
        self.wait = self.draw(4);
        self.sent = Some(if self.draw(5) == 1 { 99 } else { bytes[0] });
        [SendResult::Left, SendResult::Failed, SendResult::TimedOut][self.draw(3)]
    }

    fn sleep(&mut self, seconds: f64) {
        write!(self.trace, "w{},", seconds.to_bits()).unwrap()
    }
    fn log(&mut self, event: Event<'_>) {
        if self.trace_logs {
            write!(self.trace, "l{},", event.line()).unwrap();
        }
    }
}

fn fixture(seed: u32, trace_logs: bool, unicode: bool) -> (Fake, Vec<[u8; 1]>, Timing) {
    let mut f =
        Fake { state: seed, trace_logs, hints: if unicode { &UNICODE_HINTS } else { &HINTS }, ..Default::default() };
    let data: Vec<_> = (0..f.draw(6)).map(|_| [f.draw(4) as u8]).collect();
    let timing = Timing { attempts: f.draw(5) as i64, interval: TIMES[f.draw(TIMES.len())], post_delay: 2. };
    f.fail = f.draw(16);
    for _ in 0..f.draw(7) {
        let doc =
            (f.draw(22) as i32 + 1, f.draw(f.hints.len()), f.draw(f.hints.len()), f.draw(3) as i64, f.draw(6) as u8);
        f.initial.push(doc);
    }
    (f, data, timing)
}

fn result(f: &Fake, o: Outcome<'_>, names: [&str; 5]) -> String {
    let posted = names
        .map(|name| {
            let key = canonical(name);
            o.posted.iter().find(|(name, _)| canonical(name) == key).map(|(_, id)| *id).unwrap_or(0).to_string()
        })
        .join(",");
    format!(
        "{}|{posted}|{}|{}|{}{}{}",
        f.trace,
        o.unconfirmed.join(""),
        o.mismatched.join(""),
        o.posts_made,
        o.stopped_early,
        o.history_readable
    )
}

pub fn answer(seed: u32) -> String {
    answer_with_logs(seed, false)
}

pub fn answer_with_logs(seed: u32, logs: bool) -> String {
    let (mut f, data, timing) = fixture(seed, logs, false);
    let files: Vec<_> = NAMES.iter().zip(&data).map(|(&name, bytes)| File { name, bytes }).collect();
    let o = Plan::new(&files, timing).unwrap().run(&mut f).unwrap();
    result(&f, o, NAMES)
}

pub fn owned_answer(seed: u32, logs: bool) -> String {
    owned_answer_mode(seed, logs, false)
}

pub fn owned_answer_mode(seed: u32, logs: bool, unicode: bool) -> String {
    let names = if unicode { UNICODE_NAMES } else { NAMES };
    let (mut f, data, timing) = fixture(seed, logs, unicode);
    let mut packet = Vec::new();
    let mut ranges = Vec::new();
    for (&name, bytes) in names.iter().zip(&data) {
        let start = packet.len();
        packet.extend_from_slice(name.as_bytes());
        let end = packet.len();
        packet.extend_from_slice(bytes);
        ranges.push(OwnedFile { name: start..end, bytes: end..packet.len() });
    }
    let mut machine = Machine::owned(packet, ranges, timing).unwrap();
    let mut effect = machine.advance(Reply::Begin).unwrap();
    loop {
        for &notice in machine.notices() {
            f.log(machine.event(notice).unwrap());
        }
        let reply = match effect {
            Effect::Scan(from) => Reply::Scanned(f.scan(from)),
            Effect::Download { .. } => Reply::Downloaded(f.download(machine.pending_document().unwrap())),
            Effect::Send(index) => {
                let file = machine.file(index).unwrap();
                Reply::Sent(f.send(file.name, file.bytes))
            }
            Effect::Sleep(seconds) => {
                f.sleep(seconds);
                Reply::Slept
            }
            Effect::Done => return result(&f, machine.outcome().unwrap(), names),
        };
        effect = machine.advance(reply).unwrap();
    }
}
