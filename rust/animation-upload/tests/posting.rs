use std::collections::BTreeMap;
use telegram_animation_upload::*;

const A: &[u8] = b"animation a";
const B: &[u8] = b"animation b";
const C: &[u8] = b"animation c";

type Post = (i32, Option<String>, Vec<u8>);

struct Fake {
    items: Vec<Post>,
    hidden: Vec<(usize, Post)>,
    next_id: i32,
    sends: Vec<String>,
    downloads: usize,
    on_send: fn(&mut Fake, &str, &[u8]) -> SendResult,
}

impl Fake {
    fn new(on_send: fn(&mut Fake, &str, &[u8]) -> SendResult) -> Self {
        Self { items: vec![], hidden: vec![], next_id: 1, sends: vec![], downloads: 0, on_send }
    }

    fn post(&mut self, file_name: Option<&str>, data: &[u8], visible_after: usize) {
        let item = (self.next_id, file_name.map(str::to_owned), data.to_vec());
        self.next_id += 1;
        match visible_after {
            0 => self.items.push(item),
            scans => self.hidden.push((scans, item)),
        }
    }
}

impl Channel for Fake {
    fn scan(&mut self, from: i32) -> Option<Window> {
        let mut still_hidden = vec![];
        for (scans, item) in self.hidden.drain(..) {
            if scans <= 1 {
                self.items.push(item);
            } else {
                still_hidden.push((scans - 1, item));
            }
        }
        self.hidden = still_hidden;
        let mut window = Window::default();
        for (source, (id, file_name, data)) in self.items.iter().enumerate() {
            if *id > from && *id <= from + 100 {
                window.message_ids.push(*id);
                if !data.is_empty() {
                    let size = data.len() as i64;
                    let file_name = file_name.clone();
                    window.documents.push(Document {
                        source,
                        message_id: *id,
                        file_name,
                        caption: String::new(),
                        size,
                    });
                }
            }
        }
        Some(window)
    }

    fn download(&mut self, document: &Document) -> Option<&[u8]> {
        self.downloads += 1;
        Some(&self.items[document.source].2)
    }

    fn send(&mut self, name: &str, bytes: &[u8]) -> SendResult {
        self.sends.push(name.to_owned());
        (self.on_send)(self, name, bytes)
    }

    fn sleep(&mut self, _: f64) {}

    fn log(&mut self, _: Event<'_>) {}
}

fn posting(fake: &mut Fake, name: &str, bytes: &[u8]) -> SendResult {
    fake.post(Some(&format!("{name}.tgs.gz")), bytes, 0);
    SendResult::Left
}

fn run<'a>(fake: &mut Fake, files: &'a [File<'a>]) -> Outcome<'a> {
    Plan::new(files, Timing { attempts: 3, interval: 0.0, post_delay: 0.0 }).unwrap().run(fake).unwrap()
}

fn files<'a>(names: &[(&'a str, &'a [u8])]) -> Vec<File<'a>> {
    names.iter().map(|&(name, bytes)| File { name, bytes }).collect()
}

fn ids<'a>(posted: &[(&'a str, i32)]) -> BTreeMap<&'a str, i32> {
    posted.iter().copied().collect()
}

#[test]
fn a_send_without_a_local_mapping_is_confirmed_from_history() {
    let mut fake = Fake::new(posting);
    let two = files(&[("a", A), ("b", B)]);
    let outcome = run(&mut fake, &two);
    assert_eq!(outcome.posted, ids(&[("a", 1), ("b", 2)]));
    assert_eq!(fake.sends, ["a", "b"]);
    assert!(!outcome.stopped_early);
}

#[test]
fn a_slow_confirmation_never_posts_twice() {
    let mut fake = Fake::new(|fake, name, bytes| {
        fake.post(Some(&format!("{name}.tgs.gz")), bytes, if name == "a" { 2 } else { 0 });
        SendResult::TimedOut
    });
    let two = files(&[("a", A), ("b", B)]);
    let outcome = run(&mut fake, &two);
    assert_eq!(fake.sends, ["a", "b"]);
    assert_eq!(outcome.posted, ids(&[("a", 1), ("b", 2)]));
    assert_eq!(outcome.posts_made, 2);
}

#[test]
fn a_post_under_another_name_or_none_is_recognised_by_size_and_bytes() {
    let mut sticker = Fake::new(|fake, _, bytes| {
        fake.post(Some("AnimatedSticker.tgs"), bytes, 0);
        SendResult::Left
    });
    let one = files(&[("a", A)]);
    let outcome = run(&mut sticker, &one);
    assert_eq!(outcome.posted, ids(&[("a", 1)]));
    assert!(outcome.unconfirmed.is_empty());

    let mut unnamed = Fake::new(|fake, _, bytes| {
        fake.post(None, bytes, 0);
        SendResult::Left
    });
    let two = files(&[("a", A), ("b", B)]);
    assert_eq!(run(&mut unnamed, &two).posted, ids(&[("a", 1), ("b", 2)]));
}

#[test]
fn the_run_stops_after_the_first_unconfirmed_post() {
    let mut fake = Fake::new(|_, _, _| SendResult::TimedOut);
    let three = files(&[("a", A), ("b", B), ("c", C)]);
    let outcome = run(&mut fake, &three);
    assert_eq!(fake.sends, ["a"]);
    assert!(outcome.stopped_early);
    assert_eq!(outcome.unconfirmed, ["a", "b", "c"]);
}

#[test]
fn an_altered_post_stops_the_run_and_is_reported() {
    let mut fake = Fake::new(|fake, name, _| {
        fake.post(Some(&format!("{name}.tgs.gz")), b"altered", 0);
        SendResult::Left
    });
    let two = files(&[("a", A), ("b", B)]);
    let outcome = run(&mut fake, &two);
    assert_eq!(fake.sends, ["a"]);
    assert_eq!(outcome.mismatched, ["a"]);
    assert!(outcome.stopped_early);
}

#[test]
fn regzipped_bytes_under_another_name_are_not_accepted() {
    let mut fake = Fake::new(|fake, _, bytes| {
        let mut regzipped = bytes.to_vec();
        *regzipped.last_mut().unwrap() ^= 0xff;
        fake.post(Some("AnimatedSticker.tgs"), &regzipped, 0);
        SendResult::Left
    });
    let two = files(&[("a", A), ("b", B)]);
    let outcome = run(&mut fake, &two);
    assert_eq!(fake.sends, ["a"]);
    assert!(outcome.posted.is_empty());
    assert!(outcome.stopped_early);
}

#[test]
fn earlier_posts_are_reused_whatever_their_name() {
    let mut fake = Fake::new(posting);
    for _ in 0..3 {
        fake.post(None, b"", 0);
    }
    fake.post(Some("AnimatedSticker.tgs"), A, 0);
    fake.post(Some("AnimatedSticker.tgs"), A, 0);
    fake.post(Some("b.tgs"), B, 0);
    let three = files(&[("a", A), ("b", B), ("c", C)]);
    let outcome = run(&mut fake, &three);
    assert_eq!(fake.sends, ["c"]);
    assert_eq!(outcome.posted, ids(&[("a", 4), ("b", 6), ("c", 7)]));
}

#[test]
fn deleted_posts_are_sent_again_and_history_past_an_empty_window_is_read() {
    let mut deleted = Fake::new(posting);
    deleted.post(None, b"", 0);
    deleted.next_id = 7;
    let one = files(&[("a", A)]);
    assert_eq!(run(&mut deleted, &one).posted, ids(&[("a", 7)]));
    assert_eq!(deleted.sends, ["a"]);

    let mut far = Fake::new(posting);
    far.post(None, b"", 0);
    far.next_id = 150;
    far.post(None, A, 0);
    assert_eq!(run(&mut far, &one).posted, ids(&[("a", 150)]));
    assert!(far.sends.is_empty());

    let mut past_a_gap = Fake::new(posting);
    past_a_gap.post(None, b"", 0);
    past_a_gap.next_id = 250;
    past_a_gap.post(None, A, 0);
    assert_eq!(run(&mut past_a_gap, &one).posted, ids(&[("a", 250)]));
}

#[test]
fn a_failed_send_counts_as_one_post_and_stops_the_run() {
    let mut fake = Fake::new(|_, _, _| SendResult::Failed);
    let two = files(&[("a", A), ("b", B)]);
    let outcome = run(&mut fake, &two);
    assert_eq!(outcome.posts_made, 1);
    assert!(outcome.stopped_early);
    assert_eq!(fake.sends, ["a"]);
}

#[test]
fn only_documents_of_a_matching_size_are_downloaded() {
    let mut fake = Fake::new(posting);
    fake.post(Some("photo.jpg"), &[1; 500], 0);
    let one = files(&[("a", A)]);
    run(&mut fake, &one);
    assert_eq!(fake.downloads, 1);
}
