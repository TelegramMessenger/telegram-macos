use std::io::{BufRead, Write};

use telegram_assistant_chats::{Chat, ChatList, Edit, Place, Places};

fn main() {
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    for line in std::io::stdin().lock().lines() {
        writeln!(out, "{}", answer(&line.unwrap())).unwrap();
    }
}

fn number(word: &str) -> i64 {
    word.parse().unwrap()
}

fn place(word: &str) -> Option<Place> {
    match number(word) {
        -3 => None,
        -2 => Some(Place::Window),
        -1 => Some(Place::Panel),
        id => Some(Place::Editor(id as i32)),
    }
}

pub fn answer(line: &str) -> String {
    let mut parts = line.split(';');
    let head: Vec<&str> = parts.next().unwrap().split(' ').collect();
    let mut keys = Vec::new();
    let chats: Vec<Chat<u32>> = parts
        .map(|part| {
            let w: Vec<&str> = part.split(' ').collect();
            let n = |at: usize| number(w[at]);
            let flag = |at: usize| n(at) != 0;
            keys.push(w[14].to_string());
            Chat {
                id: n(0) as i32,
                project: u32::try_from(n(1)).ok(),
                created: n(2) as i32,
                updated: n(3) as i32,
                unread: n(4),
                is_main: flag(5),
                is_disposable: flag(6),
                is_temporary: flag(7),
                is_blank: flag(8),
                is_empty: flag(9),
                places: Places::of(n(10), flag(11), flag(12), flag(13)),
            }
        })
        .collect();
    let [current, place_word, replaces, shared, project, progress, key, gone, created] = head[..] else {
        panic!("{line}")
    };
    let list = ChatList::new(&chats, number(current) as i32);
    let edits = |edits: Vec<Edit<u32>>| {
        let word = |edit: &Edit<u32>| match edit {
            Edit::Remove(id) => format!("r{id}"),
            Edit::StartOver(id) => format!("s{id}"),
            Edit::Create(project) => format!("c{}", project.map_or(-1, i64::from)),
        };
        edits.iter().map(word).collect::<Vec<_>>().join(",")
    };
    let fresh = list.fresh(u32::try_from(number(project)).ok(), place(place_word), shared == "1");
    let gone = number(gone) as i32;
    let gone_places = chats.iter().find(|chat| chat.id == gone).map_or_else(Places::default, |chat| chat.places);
    let emptied = list.emptied(gone, gone_places);
    let same = list.same(gone, number(created) as i32).map_or(-1, |chat| i64::from(chat.id));
    let has_key = |chat: &Chat<u32>| {
        let at = chats.iter().position(|other| std::ptr::eq(other, chat)).unwrap();
        keys[at] == key
    };
    let receiver = list.receiver(has_key, key.starts_with('t'), progress == "1");
    format!(
        "{}|{}|{}|{}{}{}|{same}|{}",
        edits(fresh),
        edits(list.spare()),
        edits(list.left_temporary(place(place_word), replaces == "1")),
        u8::from(emptied.window),
        u8::from(emptied.panel),
        u8::from(emptied.editor),
        receiver.map_or(-1, i64::from),
    )
}
