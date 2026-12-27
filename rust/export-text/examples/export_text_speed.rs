use std::error::Error;
use std::fs;
use std::hint::black_box;
use std::io::Write;
use std::time::Instant;
use telegram_export_text::Node::{self, *};
use telegram_export_text::{
    Account, ChatEntry, ExportName, IndexPage, JsonText, LengthUnit, ListEntry, Marks, MenuItem, chats_page, escape,
    index_page, list_page,
};

struct Chat {
    title: String,
    initials: String,
    info: [String; 2],
    href: String,
    photo: Option<String>,
}

fn chats(count: usize) -> Vec<Chat> {
    let chat = |i: usize| Chat {
        title: if i.is_multiple_of(3) {
            format!("Группа «Друзья» {i}")
        } else {
            format!("Tom & \"Jerry\" <{i}>")
        },
        initials: format!("A{}", i % 10),
        info: [format!("{} messages", i * 7), "Last active: 27.12.2026".into()],
        href: format!("chats/{i}_Chat #{i}/messages.html"),
        photo: i.is_multiple_of(5).then(|| format!("chats/{i}_Chat #{i}/photos/avatar.jpg")),
    };
    (0..count).map(chat).collect()
}

struct Message {
    texts: [String; 6],
    index: usize,
}

fn message(index: usize) -> Message {
    let words = if index.is_multiple_of(3) {
        format!("Привет! Посмотри https://example.com/{index}?a=1&b=2 и ответь 👍 ")
    } else {
        format!("See the notes at https://example.com/{index} and tell me \"yes\" or no.\n")
    };
    let from = if index.is_multiple_of(2) { "Фёдор " } else { "Alice \"A\" " };
    let texts = [
        format!("2026-12-27T03:58:1{}", index % 10),
        (1_798_300_000 + index).to_string(),
        format!("{from}{}", index % 40),
        words.repeat(1 + index % 4),
        words,
        format!("https://example.com/{index}"),
    ];
    Message { texts, index }
}

fn write_nodes<'a>(message: &'a Message, photo: &'a str, nodes: &mut Vec<Node<'a>>) {
    let index = message.index;
    let [date, seconds, from, text, words, link] = &message.texts;
    let mut fields = 7;
    nodes.clear();
    nodes.extend([Object(0), Text("id"), Integer(index as i64), Text("type"), Text("message")]);
    nodes.extend([Text("date"), Text(date), Text("date_unixtime"), Text(seconds), Text("from"), Text(from)]);
    nodes.extend([Text("from_id"), Integer(5_000_000_000 + index as i64), Text("text"), Text(text)]);
    if index.is_multiple_of(4) {
        fields += 1;
        nodes.extend([Text("text_entities"), List(3)]);
        nodes.extend([Object(2), Text("type"), Text("plain"), Text("text"), Text(words)]);
        nodes.extend([
            Object(3),
            Text("type"),
            Text("text_link"),
            Text("text"),
            Text("link"),
            Text("href"),
            Text(link),
        ]);
        nodes.extend([Object(2), Text("type"), Text("bold"), Text("text"), Text("жирный")]);
    }
    if index.is_multiple_of(5) {
        fields += 1;
        nodes.extend([Text("reactions"), List(2), Object(3), Text("type"), Text("emoji"), Text("emoji"), Text("👍")]);
        nodes.extend([Text("count"), Integer(index as i64 % 9 + 1)]);
        nodes.extend([Object(2), Text("type"), Text("paid"), Text("count"), Integer(2)]);
    }
    if index.is_multiple_of(6) {
        fields += 3;
        nodes.extend([Text("photo"), Text(photo), Text("width"), Integer(1280), Text("height"), Integer(720)]);
    }
    if index.is_multiple_of(50) {
        fields += 1;
        nodes.extend([Text("location_information"), Object(2)]);
        nodes.extend([Text("latitude"), Number(41.311081 + index as f64 / 1000.0)]);
        nodes.extend([Text("longitude"), Number(69.240562)]);
    }
    nodes[0] = Object(fields);
}

fn json(count: usize, out: &mut fs::File) -> std::io::Result<usize> {
    let messages: Vec<_> = (0..1_000).map(message).collect();
    let photos: Vec<_> = (0..1_000).map(|index| format!("photos/photo_{index}.jpg")).collect();
    let mut nodes = Vec::new();
    let mut json = JsonText::new("about");
    let mut written = 0;
    json.begin_chats("chats");
    json.begin_chat("Chat", "private_group", 7);
    for index in 0..count {
        write_nodes(&messages[index % 1_000], &photos[index % 1_000], &mut nodes);
        json.message(&nodes);
        if json.bytes().len() > 65_536 {
            out.write_all(json.bytes())?;
            written += json.bytes().len();
            json.clear();
        }
    }
    json.end_chat();
    json.finish();
    out.write_all(json.bytes())?;
    Ok(written + json.bytes().len())
}

fn batches(count: usize, out: &mut fs::File) -> std::io::Result<usize> {
    let messages: Vec<_> = (0..1_000).map(message).collect();
    let photos: Vec<_> = (0..1_000).map(|index| format!("photos/photo_{index}.jpg")).collect();
    let nodes: Vec<Vec<Node>> = messages
        .iter()
        .zip(&photos)
        .map(|(message, photo)| {
            let mut nodes = Vec::new();
            write_nodes(message, photo, &mut nodes);
            nodes
        })
        .collect();
    let slices: Vec<&[Node]> = (0..BATCH).map(|index| nodes[index % 1_000].as_slice()).collect();
    let mut json = JsonText::new("about");
    let mut written = 0;
    json.begin_chats("chats");
    json.begin_chat("Chat", "private_group", 7);
    let mut left = count;
    while left > 0 {
        let take = left.min(BATCH);
        json.messages(&slices[..take]);
        left -= take;
        out.write_all(json.bytes())?;
        written += json.bytes().len();
        json.clear();
    }
    json.end_chat();
    json.finish();
    out.write_all(json.bytes())?;
    Ok(written + json.bytes().len())
}

const BATCH: usize = 32_000;

fn main() -> Result<(), Box<dyn Error>> {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let [kind, size, rounds, output] = &arguments[..] else {
        return Err(
            "plain, marks, arabic, emoji, index, list, chats, json or names, the size, the rounds, a file".into()
        );
    };
    let size: usize = size.parse()?;
    let part = match kind.as_str() {
        "plain" => {
            "The quick brown fox jumps over the lazy dog, and then it writes a long letter to everybody in the chat. "
        }
        "marks" => "<a href=\"x\">&\"b\"</a> & <b>\"c\"</b> ",
        "arabic" => "مرحبا بالعالم، هذه رسالة طويلة إلى جميع الأصدقاء في المحادثة. ",
        _ => "👨‍👩‍👧😀🇺🇿👍🏽❤️",
    };
    let is_text = ["plain", "marks", "arabic", "emoji"].contains(&kind.as_str());
    let text = if is_text { part.repeat(size.div_ceil(part.len())) } else { String::new() };
    let chats = chats(if ["index", "list", "chats"].contains(&kind.as_str()) { size } else { 0 });
    let info: Vec<_> = chats.iter().map(|chat| chat.info.each_ref().map(String::as_str)).collect();
    let entries: Vec<_> = chats
        .iter()
        .zip(&info)
        .enumerate()
        .map(|(i, (chat, info))| ListEntry {
            color_index: i as i64,
            initials: &chat.initials,
            title: &chat.title,
            subtitle: i.is_multiple_of(2).then_some("Private group"),
            info,
            href: (!i.is_multiple_of(4)).then_some(&chat.href),
            photo: chat.photo.as_deref(),
        })
        .collect();
    let panes: Vec<_> = chats
        .iter()
        .zip(&entries)
        .map(|(chat, &ListEntry { color_index, initials, title, subtitle, photo, .. })| ChatEntry {
            color_index,
            initials,
            title,
            subtitle,
            href: &chat.href,
            photo,
        })
        .collect();
    let counters: Vec<_> =
        (0..8).map(|i| [format!("Section {i}"), (i * 100).to_string(), format!("section{i}.html")]).collect();
    let menu: Vec<_> =
        counters.iter().map(|[title, counter, href]| MenuItem { title, counter: Some(counter), href }).collect();
    let account = Some(Account { name: "Фёдор & Co", photo: None, color_index: 2, initials: "ФC" });
    let index =
        IndexPage { title: "Exported data", account, menu: &menu, chats_header: Some("Chats"), chats: &entries };
    let names = if kind == "names" { size } else { 0 };
    let names: Vec<_> = (0..names).map(|i| format!("Отчёт: встреча / планы {i}.pdf")).collect();
    let mut file = fs::File::create(output)?;
    let mut times = Vec::new();
    let mut length = 0;
    for _ in 0..rounds.parse()? {
        let start = Instant::now();
        length = match kind.as_str() {
            "index" => write(&mut file, index_page(&index))?,
            "list" => write(&mut file, list_page("Contacts", Some("About"), &entries))?,
            "chats" => write(&mut file, chats_page("Chats", &panes))?,
            "json" => json(size, &mut file)?,
            "batches" => batches(size, &mut file)?,
            "names" => {
                let name = |name: &String| ExportName::file(name, "12_", "").component(LengthUnit::DecomposedUtf16, "");
                names.iter().map(|raw| name(raw).len()).sum()
            }
            _ => black_box(escape(&text, Marks::Page)).len(),
        };
        times.push(start.elapsed().as_secs_f64() * 1e3);
    }
    times.sort_by(f64::total_cmp);
    let (Some(least), Some(most)) = (times.first(), times.last()) else { return Ok(()) };
    let middle = times[times.len() / 2];
    println!(
        "rust {kind} {size}: median {middle:.2} ms ({least:.2} .. {most:.2}), {:.0} MB/s, out {length}",
        length as f64 / middle / 1e3
    );
    Ok(())
}

fn write(file: &mut fs::File, page: Vec<u8>) -> std::io::Result<usize> {
    file.write_all(&page)?;
    Ok(page.len())
}
