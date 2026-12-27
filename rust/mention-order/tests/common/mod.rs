use telegram_mention_order::{
    Candidate, Kind, Labels, Member, Name, Search, Source, commands, hashtags, mentions, ordered, searched_mentions,
};

const LABELS: Labels<'_> = Labels { hidden: "Hidden", deleted: "Deleted" };

fn optional(word: &str) -> Option<&str> {
    match word {
        "-" => None,
        "~" => Some(""),
        "CR" => Some("\r"),
        "CRLF" => Some("\r\n"),
        _ => Some(word),
    }
}

fn indices(values: impl IntoIterator<Item = usize>) -> String {
    values.into_iter().map(|n| n.to_string()).collect::<Vec<_>>().join(",")
}

pub fn answer(line: &str) -> String {
    let mut fields = line.split_ascii_whitespace();
    let mut next = || fields.next().unwrap();
    let query = optional(next()).unwrap();
    let flags = next().parse::<u32>().unwrap();
    let on = |bit: u32| flags & (1 << bit) != 0;
    let count = next().parse::<usize>().unwrap();
    let authors: Vec<i64> = (0..next().parse().unwrap()).map(|_| next().parse().unwrap()).collect();
    let n = next().parse::<usize>().unwrap();
    let mut members = Vec::new();
    let mut candidates = Vec::new();
    let mut scores = Vec::new();
    for _ in 0..n {
        let id = next().parse::<i64>().unwrap();
        let kind = next();
        let first = optional(next());
        let last = optional(next());
        let phone = optional(next());
        let username = optional(next());
        let name_matches = next() == "1";
        scores.push(next().parse::<f64>().unwrap());
        let name = match kind {
            "u" | "b" => Name::User { first, last, phone, anonymous: id == -1 },
            _ => Name::Other { title: first.unwrap_or_default(), fallback: last },
        };
        let kind = match kind {
            "u" => Kind::User,
            "b" => Kind::InlineBot,
            _ => Kind::Other,
        };
        members.push(Member { id, name });
        candidates.push(Candidate {
            id,
            kind,
            username,
            name_matches,
            has_raw_title: !name.raw().is_empty(),
            deleted: name.title(LABELS) == "Deleted",
        });
    }
    let split = 2 + count;
    let peers = &candidates[2..split];
    let chats = &candidates[split..];
    let recent: Vec<_> = chats.iter().copied().zip(scores[split..].iter().copied()).collect();
    let account = candidates[0];
    let order = ordered(&members[2..split], &authors, on(0).then_some(account.id), LABELS).unwrap();
    let normal = mentions(peers, &recent, on(1).then_some(candidates[1]), query, account.id, on(2)).unwrap();
    let search =
        Search { includes_nameless: on(3), includes_inline_bots: on(4), excluded: on(5).then_some(account.id) };
    let found = searched_mentions(peers, chats, on(6).then_some(account), query, search).unwrap();
    let slot = |source| match source {
        Source::Account => 0,
        Source::Paired => 1,
        Source::Member(i) => 2 + i,
        Source::Recent(i) | Source::Chat(i) => split + i,
    };
    let words: Vec<_> = candidates.iter().filter_map(|c| c.username).collect();
    let tags = hashtags(&words, query).unwrap().into_iter().map(|i| words[i]).collect::<Vec<_>>().join(",");
    let tags = tags.bytes().map(|b| b.to_string()).collect::<Vec<_>>().join(",");
    let titles = members
        .iter()
        .map(|member| format!("{}|{}", member.name.title(LABELS), member.name.raw()).replace("\r\n", "CRLF"))
        .collect::<Vec<_>>()
        .join(",");
    [
        indices(order.into_iter().map(|i| i + 2)),
        indices(normal.into_iter().map(slot)),
        indices(found.into_iter().map(slot)),
        tags,
        indices(commands(&words, query).unwrap()),
        titles,
    ]
    .join("/")
}
