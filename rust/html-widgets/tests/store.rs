#![forbid(unsafe_code)]
use std::path::PathBuf;
use telegram_html_widgets::files::{self, Message};
use telegram_html_widgets::store::Store;

struct Folder(PathBuf);

impl Folder {
    fn new(name: &str) -> Self {
        let path = std::env::temp_dir().join(format!("html-store-{}-{name}", std::process::id()));
        let _ = std::fs::remove_dir_all(&path);
        for base in ["first", "second"] {
            std::fs::create_dir_all(path.join(base)).unwrap();
        }
        Self(path)
    }

    fn base(&self, name: &str) -> String {
        self.0.join(name).to_str().unwrap().into()
    }

    fn names(&self, base: &str) -> Option<Vec<String>> {
        let entries = std::fs::read_dir(self.0.join(base).join("widget-storage")).ok()?;
        let mut names: Vec<String> = entries.map(|e| e.unwrap().file_name().into_string().unwrap()).collect();
        names.sort();
        Some(names)
    }

    fn file(&self, base: &str, name: &str) -> Option<Vec<u8>> {
        std::fs::read(self.0.join(base).join("widget-storage").join(name)).ok()
    }
}

impl Drop for Folder {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

#[derive(Clone)]
struct Key {
    base: String,
    account: i64,
    message: Message,
    profile: bool,
}

fn key(base: &str, peer: i64, namespace: i32, id: i32) -> Key {
    Key { base: base.into(), account: 100, message: Message { peer, namespace, id }, profile: false }
}

fn profile(base: &str, peer: i64) -> Key {
    Key { profile: true, ..key(base, peer, 0, 1) }
}

fn text(value: &str) -> Vec<u8> {
    let mut bytes = (value.len() as u32).to_le_bytes().to_vec();
    bytes.extend(value.as_bytes());
    bytes
}

fn record(message: Message) -> Vec<u8> {
    let mut bytes = message.peer.to_le_bytes().to_vec();
    bytes.extend(message.namespace.to_le_bytes());
    bytes.extend(message.id.to_le_bytes());
    bytes
}

fn ask(store: &Store, operation: u8, key: &Key, values: &str) -> Vec<u8> {
    let mut request = vec![operation];
    request.extend(text(&key.base));
    request.extend(key.account.to_le_bytes());
    request.extend(record(key.message));
    request.push(u8::from(key.profile));
    request.extend(values.as_bytes());
    store.run(&request).unwrap()
}

fn local(store: &Store, key: &Key) -> String {
    String::from_utf8(ask(store, 1, key, "")).unwrap()
}

fn session(store: &Store, key: &Key) -> String {
    String::from_utf8(ask(store, 2, key, "")).unwrap()
}

fn set_local(store: &Store, key: &Key, values: &str) -> bool {
    ask(store, 3, key, values) == [1]
}

fn flush_all(store: &Store) {
    store.run(&[6]).unwrap();
}

fn remove(store: &Store, base: &str, tail: &[u8]) {
    let mut request = vec![7];
    request.extend(text(base));
    request.extend(tail);
    store.run(&request).unwrap();
}

fn peer(value: i64) -> Vec<u8> {
    let mut bytes = vec![1];
    bytes.extend(value.to_le_bytes());
    bytes
}

fn messages(values: &[Message]) -> Vec<u8> {
    let mut bytes = vec![2];
    for value in values {
        bytes.extend(record(*value));
    }
    bytes
}

fn write(store: &Store, key: &Key, values: &str) {
    set_local(store, key, values);
    flush_all(store);
}

#[test]
fn a_message_is_found_again_by_the_name_of_its_file() {
    let folder = Folder::new("names");
    let first = folder.base("first");
    let store = Store::default();
    let found = [(5, 0, 7), (-5, 3, -7), (i64::MIN, i32::MAX, i32::MAX)];
    for (peer, namespace, id) in found {
        write(&store, &key(&first, peer, namespace, id), "v");
    }
    write(&store, &profile(&first, 777), "v");
    let expected =
        ["-5_3_-7.json", "-9223372036854775808_2147483647_2147483647.json", "5_0_7.json", "777_profile.json"];
    assert_eq!(folder.names("first").unwrap(), expected);
    let mut request = vec![9];
    request.extend(text(&first));
    let listed = store.run(&request).unwrap();
    let mut listed: Vec<&[u8]> = listed.chunks(16).collect();
    listed.sort();
    let mut expected: Vec<Vec<u8>> =
        found.iter().map(|&(peer, namespace, id)| record(Message { peer, namespace, id })).collect();
    expected.sort();
    assert_eq!(listed, expected);
    assert!(files::messages(&folder.base("second")).is_empty());
}

#[test]
fn other_names_are_not_messages() {
    for name in [
        "",
        ".json",
        "5_0_7",
        "5_0_7.txt",
        "5_0_7.JSON",
        "5_0.json",
        "5_0_7_1.json",
        "777_profile.json",
        "a_0_7.json",
        "5_a_7.json",
        "5_0_a.json",
        "5_0_7 .json",
        "9223372036854775808_0_7.json",
        "5_2147483648_7.json",
        "5_0_2147483648.json",
    ] {
        assert_eq!(Message::parse(name), None, "{name}");
    }
    assert_eq!(Message::parse("5_0_7.json"), Some(Message { peer: 5, namespace: 0, id: 7 }));
}

fn fill(folder: &Folder, store: &Store) {
    for name in ["first", "second"] {
        let base = folder.base(name);
        for key in
            [key(&base, 1, 0, 1), key(&base, 1, 0, 2), profile(&base, 1), key(&base, 12, 0, 1), key(&base, -1, 0, 1)]
        {
            write(store, &key, "v");
        }
    }
}

#[test]
fn clearing_a_chat_removes_its_messages_and_its_profile_only() {
    let folder = Folder::new("peer");
    let store = Store::default();
    fill(&folder, &store);
    remove(&store, &folder.base("first"), &peer(1));
    assert_eq!(folder.names("first").unwrap(), ["-1_0_1.json", "12_0_1.json"]);
    assert_eq!(folder.names("second").unwrap().len(), 5);
}

#[test]
fn deleted_messages_lose_their_own_files_only() {
    let folder = Folder::new("messages");
    let store = Store::default();
    fill(&folder, &store);
    let gone = [(1, 0, 1), (1, i32::MAX, 0), (3, 0, 1)].map(|(peer, namespace, id)| Message { peer, namespace, id });
    remove(&store, &folder.base("first"), &messages(&gone));
    assert_eq!(folder.names("first").unwrap(), ["-1_0_1.json", "12_0_1.json", "1_0_2.json", "1_profile.json"]);
    remove(&store, &folder.base("first"), &messages(&[]));
    assert_eq!(folder.names("first").unwrap().len(), 4);
    assert_eq!(folder.names("second").unwrap().len(), 5);
}

#[test]
fn clearing_an_account_removes_its_folder() {
    let folder = Folder::new("all");
    let store = Store::default();
    fill(&folder, &store);
    remove(&store, &folder.base("first"), &[0]);
    assert_eq!(folder.names("first"), None);
    assert!(folder.0.join("first").exists());
    assert_eq!(folder.names("second").unwrap().len(), 5);
}

#[test]
fn values_are_written_replaced_and_removed() {
    let folder = Folder::new("values");
    let first = key(&folder.base("first"), 5, 0, 1);
    let store = Store::default();
    for values in ["{\"a\":\"b\"}", "{\"a\":\"c\"}"] {
        write(&store, &first, values);
        assert_eq!(folder.file("first", "5_0_1.json").unwrap(), values.as_bytes());
        assert_eq!(local(&Store::default(), &first), values);
    }
    write(&store, &first, "");
    assert!(folder.names("first").unwrap().is_empty());
}

#[test]
fn an_account_that_is_gone_is_not_created_again() {
    let folder = Folder::new("gone");
    write(&Store::default(), &key(&folder.base("third"), 5, 0, 1), "v");
    assert!(!folder.0.join("third").exists());
}

#[test]
fn a_file_over_the_limit_is_not_read() {
    let folder = Folder::new("limit");
    let path = folder.base("first") + "/file";
    assert_eq!(files::MAXIMUM_SIZE, 262_144);
    for (size, is_read) in [(0, true), (262_144, true), (262_145, false)] {
        std::fs::write(&path, vec![0; size]).unwrap();
        assert_eq!(files::read(&path).map(|bytes| bytes.len()), is_read.then_some(size));
    }
}

#[test]
fn a_file_is_read_once() {
    let folder = Folder::new("once");
    let base = folder.base("first");
    std::fs::create_dir_all(folder.0.join("first/widget-storage")).unwrap();
    let path = folder.0.join("first/widget-storage/1_0_1.json");
    std::fs::write(&path, "old").unwrap();
    std::fs::write(folder.0.join("first/widget-storage/1_profile.json"), "own").unwrap();
    let store = Store::default();
    assert_eq!(local(&store, &key(&base, 1, 0, 1)), "old");
    std::fs::write(&path, "new").unwrap();
    assert_eq!(local(&store, &key(&base, 1, 0, 1)), "old");
    assert_eq!(local(&store, &profile(&base, 1)), "own");
    flush_all(&store);
    assert_eq!(std::fs::read(&path).unwrap(), b"new");
}

#[test]
fn every_widget_has_its_own_values() {
    let folder = Folder::new("own");
    let (first, second) = (folder.base("first"), folder.base("second"));
    let keys = [
        key(&first, 1, 0, 1),
        key(&first, 2, 0, 1),
        key(&first, 1, 1, 1),
        key(&first, 1, 0, 2),
        Key { account: 101, ..key(&first, 1, 0, 1) },
        profile(&first, 1),
        key(&second, 1, 0, 1),
    ];
    let store = Store::default();
    for (index, key) in keys.iter().enumerate() {
        set_local(&store, key, &format!("local {index}"));
        ask(&store, 4, key, &format!("session {index}"));
    }
    for (index, key) in keys.iter().enumerate() {
        assert_eq!(local(&store, key), format!("local {index}"));
        assert_eq!(session(&store, key), format!("session {index}"));
    }
}

#[test]
fn changes_within_a_second_are_written_together() {
    let folder = Folder::new("together");
    let base = folder.base("first");
    let (one, two) = (key(&base, 1, 0, 1), key(&base, 2, 0, 1));
    let store = Store::default();
    assert_eq!(telegram_html_widgets::values::WRITE_DELAY, 1.);
    assert!(set_local(&store, &one, "1"));
    assert!(!set_local(&store, &one, "2"));
    assert!(!set_local(&store, &two, "1"));
    assert_eq!(folder.names("first"), None);
    flush_all(&store);
    assert_eq!(folder.file("first", "1_0_1.json").unwrap(), b"2");
    assert_eq!(folder.file("first", "2_0_1.json").unwrap(), b"1");
    std::fs::remove_dir_all(folder.0.join("first/widget-storage")).unwrap();
    flush_all(&store);
    assert_eq!(folder.names("first"), None);
    assert_eq!(local(&store, &one), "2");
    assert!(set_local(&store, &one, ""));
}

#[test]
fn a_widget_that_closes_is_written_at_once_and_leaves_the_others_waiting() {
    let folder = Folder::new("closes");
    let base = folder.base("first");
    let (one, two) = (key(&base, 1, 0, 1), key(&base, 2, 0, 1));
    let store = Store::default();
    set_local(&store, &one, "1");
    set_local(&store, &two, "1");
    ask(&store, 5, &one, "");
    assert_eq!(folder.names("first").unwrap(), ["1_0_1.json"]);
    std::fs::remove_file(folder.0.join("first/widget-storage/1_0_1.json")).unwrap();
    ask(&store, 5, &one, "");
    assert!(folder.names("first").unwrap().is_empty());
    assert!(!set_local(&store, &one, "2"));
    flush_all(&store);
    assert_eq!(folder.names("first").unwrap(), ["1_0_1.json", "2_0_1.json"]);
}

#[test]
fn values_of_a_session_are_never_written() {
    let folder = Folder::new("session");
    let one = key(&folder.base("first"), 1, 0, 1);
    let store = Store::default();
    assert_eq!(session(&store, &one), "");
    ask(&store, 4, &one, "1");
    assert_eq!(session(&store, &one), "1");
    ask(&store, 5, &one, "");
    flush_all(&store);
    assert_eq!(folder.names("first"), None);
    assert!(set_local(&store, &one, ""));
}

#[test]
fn cleared_widgets_are_forgotten_and_not_written_later() {
    let folder = Folder::new("forgotten");
    let (base, other) = (folder.base("first"), folder.base("second"));
    let keys = [key(&base, 1, 0, 1), key(&base, 1, 0, 2), profile(&base, 1), key(&base, 2, 0, 1), key(&other, 1, 0, 1)];
    let removals: [(Vec<u8>, &[usize]); 5] = [
        (vec![0], &[0, 1, 2, 3]),
        (peer(1), &[0, 1, 2]),
        (peer(3), &[]),
        (messages(&[]), &[]),
        (messages(&[keys[0].message, Message { peer: 3, namespace: 0, id: 1 }]), &[0, 2]),
    ];
    for (removal, forgotten) in removals {
        let store = Store::default();
        for key in &keys {
            set_local(&store, key, "1");
            ask(&store, 4, key, "1");
        }
        remove(&store, &base, &removal);
        for (index, key) in keys.iter().enumerate() {
            let kept = if forgotten.contains(&index) { "" } else { "1" };
            assert_eq!(session(&store, key), kept, "{index}");
        }
        for name in ["first", "second"] {
            let _ = std::fs::remove_dir_all(folder.0.join(name).join("widget-storage"));
        }
        flush_all(&store);
        let written =
            folder.names("first").unwrap_or_default().len() + folder.names("second").unwrap_or_default().len();
        assert_eq!(written, keys.len() - forgotten.len());
    }
}

#[test]
fn deleted_messages_are_looked_for_once_a_minute() {
    let store = Store::default();
    let start = |base: &str, now: f64| {
        let mut request = vec![8];
        request.extend(now.to_le_bytes());
        request.extend(text(base));
        store.run(&request).unwrap() == [1]
    };
    assert!(start("/a", 1000.));
    assert!(!start("/a", 1000.));
    assert!(start("/b", 1030.));
    assert!(!start("/a", 1059.9));
    assert!(!start("/a", 900.));
    assert!(start("/a", 1060.));
    assert!(!start("/a", 1119.));
    assert!(!start("/b", 1089.));
    assert!(start("/b", 1200.));
}

#[test]
fn an_unreadable_request_is_refused() {
    let store = Store::default();
    let requests: [&[u8]; 7] = [&[], &[0], &[10], &[1, 9, 0, 0, 0], &[6, 0], &[7, 0, 0, 0, 0, 3], &[8, 0]];
    for request in requests {
        assert_eq!(store.run(request), None, "{request:?}");
    }
}
