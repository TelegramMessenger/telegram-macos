#![forbid(unsafe_code)]

use telegram_message_search::{Batch, MEDIA, Message, Search, lower, words};

fn decode(field: &str) -> String {
    let mut parts = field.split('~');
    let mut units: Vec<_> = parts.next().unwrap().encode_utf16().collect();
    for piece in parts {
        units.push(u16::from_str_radix(&piece[..4], 16).unwrap());
        units.extend(piece[4..].encode_utf16());
    }
    String::from_utf16_lossy(&units)
}

fn list(items: impl IntoIterator<Item = String>) -> String {
    format!("[{}]", items.into_iter().collect::<Vec<_>>().join(","))
}

fn string(s: &str) -> String {
    format!("{}:{s}", s.len())
}

fn number(n: Option<i64>) -> String {
    n.map_or_else(|| "-".into(), |n| n.to_string())
}

fn answer(line: &str) -> String {
    let fields: Vec<Vec<_>> = line.split('|').map(|s| s.split(';').map(decode).collect()).collect();
    let h = &fields[0];
    let kinds: Vec<Vec<_>> = fields[1..].iter().map(|f| f[6].split_terminator(',').collect()).collect();
    let mut buffer = String::new();
    let mut messages = Vec::new();
    let mut tokens = Vec::new();
    for (f, kinds) in fields[1..].iter().zip(&kinds) {
        let start = buffer.len();
        buffer.push_str(&f[8]);
        messages.push(Message {
            text: start..buffer.len(),
            timestamp: f[0].parse().unwrap(),
            id: &f[1],
            peer: &f[2],
            title: &f[3],
            sender: (f[4] != "-").then_some(&f[4]),
            sender_title: &f[5],
            kinds,
            link: f[7] == "1",
        });
        tokens.push(list(words(&lower(&f[8])).map(string)));
    }
    let peers: Vec<_> = h[2].split_terminator(',').collect();
    let search = Search {
        query: &h[0],
        filter: &h[1],
        peers: (h[2] != "*").then_some(&peers),
        dates: h[3].parse().unwrap_or(i64::MIN)..=h[4].parse().unwrap_or(i64::MAX),
        count: h[5].parse().unwrap_or(30),
        offset: h[6].parse().unwrap_or(0),
        reference: h[7].parse().ok(),
    };
    let batch = Batch::new(&buffer, &messages).unwrap();
    let stats = batch.analytics(search.dates.clone(), h[8].parse().unwrap_or(2000), h[9].parse().unwrap_or(20));
    let page = batch.search(&search);
    let mut media = MEDIA.into_iter().zip(stats.media).collect::<Vec<_>>();
    media.sort_unstable();
    let analytics = list([
        stats.scanned.to_string(),
        (stats.truncated as u8).to_string(),
        number(stats.earliest),
        number(stats.latest),
        stats.total_words.to_string(),
        format!("{:x}", stats.average_chars.to_bits()),
        list(stats.days.iter().map(|(date, n)| format!("[{n},{}]", string(date)))),
        list(stats.hours.iter().enumerate().map(|(hour, n)| format!("[{n},{hour}]"))),
        list(
            stats
                .senders
                .iter()
                .map(|s| format!("[{},{},{:x},{}]", s.count, string(s.id), s.share.to_bits(), string(s.title))),
        ),
        list(stats.top_words.iter().map(|(word, n)| format!("[{n},{}]", string(word)))),
        list(media.iter().map(|(_, n)| n.to_string())),
    ]);
    let hits = list(page.hits.iter().map(|hit| {
        let terms = list(hit.terms.iter().map(|&term| string(&page.terms[term])));
        format!("[{},{:x},{terms},{}]", hit.index, hit.score.to_bits(), string(&hit.snippet))
    }));
    let next = page.next_offset.map_or_else(|| "-".into(), |i| string(&format!("r:{i}")));
    let result =
        list([list(tokens), analytics, page.scanned.to_string(), (page.truncated as u8).to_string(), next, hits]);
    result.replace('\t', "~9~").replace('\r', "~13~").replace('\n', "~10~").replace('\0', "~0~")
}

#[cfg(not(test))]
fn main() {
    use std::io::{self, BufRead, Write};
    let mut output = io::BufWriter::new(io::stdout().lock());
    for line in io::stdin().lock().lines() {
        writeln!(output, "{}", answer(&line.unwrap())).unwrap();
    }
}

#[test]
fn stored_swift_answers() {
    for line in include_str!("swift.tsv").lines() {
        let (input, expected) = line.split_once('\t').unwrap();
        assert_eq!(answer(input), expected, "{input}");
    }
}

#[test]
fn text_ranges_must_be_valid_utf8_slices() {
    for range in [0..1, 0..3, 1..2] {
        assert!(Batch::new("é", &[Message { text: range, ..Message::default() }]).is_none());
    }
}

#[test]
fn limits_count_only_eligible_rows_and_require_one_more_to_truncate() {
    let mut messages = vec![Message { text: 0..3, ..Message::default() }; 10001];
    let search = Search { query: "hit", dates: 0..=0, count: 201, ..Search::default() };
    for n in [5000, 10000] {
        messages[n].timestamp = 1;
    }
    let batch = Batch::new("hit", &messages[..5001]).unwrap();
    let stats = batch.analytics(0..=0, 5001, 1);
    assert_eq!((stats.scanned, stats.truncated), (5000, false));
    let batch = Batch::new("hit", &messages).unwrap();
    let stats = batch.analytics(0..=0, 5001, 1);
    assert_eq!((stats.scanned, stats.truncated), (5000, true));
    messages[5000].timestamp = 0;
    let page = Batch::new("hit", &messages).unwrap().search(&search);
    assert_eq!((page.scanned, page.truncated, page.hits.len(), page.next_offset), (10000, false, 200, Some(200)));
    messages[10000].timestamp = 0;
    let page = Batch::new("hit", &messages).unwrap().search(&search);
    assert_eq!((page.scanned, page.truncated), (10000, true));
}

#[test]
fn existing_words_keep_counting_after_eight_thousand_distinct_words() {
    let mut text = (0..8000).map(|i| format!("w{i:04} ")).collect::<String>();
    text.push_str("aaa aaa aaa w7999");
    let messages = [Message { text: 0..text.len(), ..Message::default() }];
    let stats = Batch::new(&text, &messages).unwrap().analytics(0..=0, 1, 100);
    assert_eq!((stats.total_words, stats.top_words.len()), (8004, 50));
    assert_eq!(stats.top_words[0], ("w7999".into(), 2));
    assert_eq!(stats.top_words[1], ("w0000".into(), 1));
    assert_eq!(stats.top_words[49], ("w0048".into(), 1));
    let first = Batch::new(&text, &messages).unwrap().analytics(0..=0, 1, 1);
    assert_eq!(first.top_words, [("w7999".into(), 2)]);
}

#[test]
fn latest_days_and_first_senders_on_ties() {
    let ids: Vec<_> = (0..181).map(|i| format!("p{i:03}")).collect();
    let messages: Vec<_> = ids
        .iter()
        .enumerate()
        .map(|(i, id)| Message { timestamp: (180 - i as i64) * 86400, sender: Some(id), ..Message::default() })
        .collect();
    let stats = Batch::new("", &messages).unwrap().analytics(0..=i64::MAX, 181, 1);
    assert_eq!(stats.days.len(), 180);
    assert_eq!(stats.days[0], ("1970-01-02".into(), 1));
    assert_eq!(stats.days[179], ("1970-06-30".into(), 1));
    assert_eq!(stats.senders.len(), 50);
    assert_eq!(stats.senders[49].id, "p049");
}

#[test]
fn ranking_keeps_substring_hits_and_counts_repeated_words() {
    let text = "INVOICE 🙂 invoice|no match|invoices|invoice";
    let messages: Vec<_> = text
        .split('|')
        .scan(0, |start, body| {
            let range = *start..*start + body.len();
            *start = range.end + 1;
            Some(Message { text: range, ..Default::default() })
        })
        .collect();
    let page = Batch::new(text, &messages).unwrap().search(&Search { query: "invoice", ..Default::default() });
    assert_eq!(page.scanned, 4);
    assert_eq!(page.hits.iter().map(|hit| hit.index).collect::<Vec<_>>(), [0, 2, 3]);
    assert_eq!(page.hits[1].score, page.hits[2].score);
    assert_eq!(lower("ΟΣ 🙂 INVOICE"), "οσ 🙂 invoice");
}

#[test]
fn ranked_pages_keep_input_order_when_normalized_ids_tie() {
    let ids = ["a", "e\u{301}", "z", "é"];
    let messages: Vec<_> = (0..256)
        .map(|i| Message { text: 0..3, id: ids[i % 4], timestamp: (i / 4 % 2) as i64, ..Default::default() })
        .collect();
    let batch = Batch::new("hit", &messages).unwrap();
    let mut expected = Vec::new();
    for timestamp in [1, 0] {
        for group in [&[1, 3][..], &[2], &[0]] {
            expected.extend((0..256).filter(|i| i / 4 % 2 == timestamp && group.contains(&(i % 4))));
        }
    }
    for (offset, count) in [(0, 30), (30, 30), (61, 4), (120, 25), (55, 200), (255, 30), (256, 1)] {
        let page = batch.search(&Search { query: "hit", offset, count, ..Default::default() });
        let start = offset as usize;
        let end = (start + count as usize).min(messages.len());
        assert_eq!(page.hits.iter().map(|hit| hit.index).collect::<Vec<_>>(), expected[start..end]);
        assert_eq!(page.next_offset, (end < messages.len()).then_some(end));
    }
}
