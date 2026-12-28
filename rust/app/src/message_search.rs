use loom_bridge::{LoomBridgeAnswer, bytes};
use std::str;
use telegram_message_search::{Batch, MEDIA, Message, Search, lower, words as split_words};

const MAX_QUERY_BYTES: usize = 1024;

struct Reader<'a> {
    rest: &'a [u8],
}

impl<'a> Reader<'a> {
    fn take(&mut self, count: usize) -> Option<&'a [u8]> {
        let (head, tail) = self.rest.split_at_checked(count)?;
        self.rest = tail;
        Some(head)
    }

    fn u8(&mut self) -> Option<u8> {
        Some(self.take(1)?[0])
    }

    fn bool(&mut self) -> Option<bool> {
        match self.u8()? {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        }
    }

    fn u64(&mut self) -> Option<u64> {
        let b: [u8; 8] = self.take(8)?.try_into().ok()?;
        Some(u64::from_le_bytes(b))
    }

    fn i64(&mut self) -> Option<i64> {
        let b: [u8; 8] = self.take(8)?.try_into().ok()?;
        Some(i64::from_le_bytes(b))
    }

    fn len(&mut self) -> Option<usize> {
        self.u64()?.try_into().ok()
    }

    fn str(&mut self) -> Option<&'a str> {
        let n = self.len()?;
        str::from_utf8(self.take(n)?).ok()
    }

    fn opt_str(&mut self) -> Option<Option<&'a str>> {
        if self.bool()? { Some(Some(self.str()?)) } else { Some(None) }
    }

    fn opt_i64(&mut self) -> Option<Option<i64>> {
        if self.bool()? { Some(Some(self.i64()?)) } else { Some(None) }
    }

    fn str_list(&mut self) -> Option<Vec<&'a str>> {
        let n = self.len()?;
        if n > self.rest.len() / 8 {
            return None;
        }
        let mut out = Vec::with_capacity(n);
        for _ in 0..n {
            out.push(self.str()?);
        }
        Some(out)
    }
}

fn push_u64(out: &mut Vec<u8>, v: u64) {
    out.extend_from_slice(&v.to_le_bytes());
}

fn push_i64(out: &mut Vec<u8>, v: i64) {
    out.extend_from_slice(&v.to_le_bytes());
}

fn push_f64(out: &mut Vec<u8>, v: f64) {
    out.extend_from_slice(&v.to_bits().to_le_bytes());
}

fn push_str(out: &mut Vec<u8>, s: &str) {
    push_u64(out, s.len() as u64);
    out.extend_from_slice(s.as_bytes());
}

pub fn words(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let text = str::from_utf8(input).ok()?;
        let lowered = lower(text);
        let list: Vec<&str> = split_words(&lowered).collect();
        let mut out = Vec::with_capacity(8 + list.len() * 12);
        push_u64(&mut out, list.len() as u64);
        for w in list {
            push_str(&mut out, w);
        }
        Some(out)
    })
}

pub fn analytics(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut r = Reader { rest: input };
        let from = r.opt_i64()?.unwrap_or(i64::MIN);
        let to = r.opt_i64()?.unwrap_or(i64::MAX);
        let max_messages = r.i64()?;
        let top_words = r.i64()?;
        let text = r.str()?;
        let count = r.len()?;
        if count > r.rest.len() / 34 {
            return None;
        }
        let mut kinds_storage: Vec<Vec<&str>> = Vec::with_capacity(count);
        struct Raw<'a> {
            start: usize,
            end: usize,
            timestamp: i64,
            sender: Option<&'a str>,
            sender_title: &'a str,
            link: bool,
        }
        let mut raw = Vec::with_capacity(count);
        for _ in 0..count {
            let start = r.len()?;
            let end = r.len()?;
            if start > end || end > text.len() {
                return None;
            }
            let timestamp = r.i64()?;
            let sender = r.opt_str()?;
            let sender_title = r.str()?;
            let link = r.bool()?;
            let kinds = r.str_list()?;
            kinds_storage.push(kinds);
            raw.push(Raw { start, end, timestamp, sender, sender_title, link });
        }
        if !r.rest.is_empty() {
            return None;
        }
        let mut messages = Vec::with_capacity(count);
        for (item, kinds) in raw.into_iter().zip(kinds_storage.iter()) {
            messages.push(Message {
                text: item.start..item.end,
                timestamp: item.timestamp,
                sender: item.sender,
                sender_title: item.sender_title,
                kinds: kinds.as_slice(),
                link: item.link,
                peer: "",
                title: "",
                id: "",
            });
        }
        let batch = Batch::new(text, &messages)?;
        let stats = batch.analytics(from..=to, max_messages, top_words);
        let mut out = Vec::with_capacity(512 + stats.days.len() * 24 + stats.senders.len() * 48 + stats.top_words.len() * 24);
        push_u64(&mut out, stats.scanned as u64);
        out.push(u8::from(stats.truncated));
        match stats.earliest {
            Some(v) => { out.push(1); push_i64(&mut out, v); }
            None => out.push(0),
        }
        match stats.latest {
            Some(v) => { out.push(1); push_i64(&mut out, v); }
            None => out.push(0),
        }
        push_u64(&mut out, stats.days.len() as u64);
        for (day, n) in &stats.days {
            push_str(&mut out, day);
            push_u64(&mut out, *n as u64);
        }
        for &h in &stats.hours {
            push_u64(&mut out, h as u64);
        }
        push_u64(&mut out, stats.senders.len() as u64);
        for s in &stats.senders {
            push_str(&mut out, s.id);
            push_str(&mut out, s.title);
            push_u64(&mut out, s.count as u64);
            push_f64(&mut out, s.share);
        }
        push_u64(&mut out, stats.top_words.len() as u64);
        for (w, n) in &stats.top_words {
            push_str(&mut out, w);
            push_u64(&mut out, *n as u64);
        }
        debug_assert_eq!(stats.media.len(), MEDIA.len());
        for &m in &stats.media {
            push_u64(&mut out, m as u64);
        }
        push_u64(&mut out, stats.total_words as u64);
        push_f64(&mut out, stats.average_chars);
        Some(out)
    })
}

pub fn rank(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut r = Reader { rest: input };
        let query = r.str()?;
        if query.len() > MAX_QUERY_BYTES {
            return None;
        }
        let peers_storage = if r.bool()? { Some(r.str_list()?) } else { None };
        let filter = r.str()?;
        let min_date = r.opt_i64()?.unwrap_or(i64::MIN);
        let max_date = r.opt_i64()?.unwrap_or(i64::MAX);
        let count_limit = r.i64()?;
        let offset = r.i64()?;
        let reference = r.opt_i64()?;
        let text = r.str()?;
        let doc_count = r.len()?;
        if doc_count > r.rest.len() / 49 {
            return None;
        }
        let mut kinds_storage: Vec<Vec<&str>> = Vec::with_capacity(doc_count);
        struct Raw<'a> {
            start: usize,
            end: usize,
            timestamp: i64,
            peer: &'a str,
            title: &'a str,
            id: &'a str,
            link: bool,
        }
        let mut raw = Vec::with_capacity(doc_count);
        for _ in 0..doc_count {
            let start = r.len()?;
            let end = r.len()?;
            if start > end || end > text.len() {
                return None;
            }
            let timestamp = r.i64()?;
            let peer = r.str()?;
            let title = r.str()?;
            let id = r.str()?;
            let link = r.bool()?;
            let kinds = r.str_list()?;
            kinds_storage.push(kinds);
            raw.push(Raw { start, end, timestamp, peer, title, id, link });
        }
        if !r.rest.is_empty() {
            return None;
        }
        let mut messages = Vec::with_capacity(doc_count);
        for (item, kinds) in raw.into_iter().zip(kinds_storage.iter()) {
            messages.push(Message {
                text: item.start..item.end,
                timestamp: item.timestamp,
                sender: None,
                sender_title: "",
                kinds: kinds.as_slice(),
                link: item.link,
                peer: item.peer,
                title: item.title,
                id: item.id,
            });
        }
        let batch = Batch::new(text, &messages)?;
        let page = batch.search(&Search {
            query,
            peers: peers_storage.as_deref(),
            filter,
            dates: min_date..=max_date,
            count: count_limit,
            offset,
            reference,
        });
        let mut out = Vec::with_capacity(64 + page.terms.len() * 16 + page.hits.len() * 96);
        push_u64(&mut out, page.scanned as u64);
        out.push(u8::from(page.truncated));
        match page.next_offset {
            Some(v) => { out.push(1); push_u64(&mut out, v as u64); }
            None => out.push(0),
        }
        push_u64(&mut out, page.terms.len() as u64);
        for t in &page.terms {
            push_str(&mut out, t);
        }
        push_u64(&mut out, page.hits.len() as u64);
        for hit in &page.hits {
            push_u64(&mut out, hit.index as u64);
            push_f64(&mut out, hit.score);
            push_u64(&mut out, hit.terms.len() as u64);
            for &ti in &hit.terms {
                push_u64(&mut out, ti as u64);
            }
            push_str(&mut out, &hit.snippet);
        }
        Some(out)
    })
}

pub fn thread_tree(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if id != 0 { return None; }
        let mut r = Reader { rest: input };
        let root = r.str()?;
        let depth = r.i64()?;
        let most = r.i64()?;
        let count = r.len()?;
        if count > r.rest.len() / 17 { return None; }
        let mut messages = Vec::with_capacity(count);
        for _ in 0..count {
            messages.push(telegram_message_search::Answer { id: r.str()?, reply_to: r.opt_str()?, timestamp: r.i64()? });
        }
        if !r.rest.is_empty() { return None; }
        let result = telegram_message_search::thread(&messages, root, depth, most)?;
        let mut out = Vec::with_capacity(25 + 48 * result.nodes.len());
        push_u64(&mut out, result.root.map_or(u64::MAX, |index| index as u64));
        push_u64(&mut out, result.nodes.len() as u64);
        push_u64(&mut out, result.depth as u64);
        out.push(u8::from(result.truncated));
        for node in result.nodes {
            push_u64(&mut out, node.message as u64);
            push_u64(&mut out, node.parent.map_or(u64::MAX, |index| index as u64));
            push_u64(&mut out, node.depth as u64);
            push_u64(&mut out, node.replies as u64);
            push_u64(&mut out, node.children.len() as u64);
            for index in node.children { push_u64(&mut out, index as u64); }
        }
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::find;

    fn answer_id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if !text.ends_with("state: 0 }") {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    #[test]
    fn words_analytics_search_and_limits_work() {
        let wid = answer_id(words(0, "Café 42!".as_bytes())).unwrap();
        let wbytes = find::<Vec<u8>>(wid).unwrap();
        let mut r = Reader { rest: &wbytes };
        assert_eq!(r.len(), Some(2));
        assert_eq!(r.str(), Some("café"));
        assert_eq!(r.str(), Some("42"));
        assert!(answer_id(words(0, &[0xff])).is_none());

        let mut big_q = Vec::new();
        push_str(&mut big_q, &"a".repeat(MAX_QUERY_BYTES + 1));
        assert!(answer_id(rank(0, &big_q)).is_none());

        let mut req = Vec::new();
        push_str(&mut req, "loom");
        req.push(0);
        push_str(&mut req, "all");
        req.push(0);
        req.push(0);
        push_i64(&mut req, 10);
        push_i64(&mut req, 0);
        req.push(0);
        push_str(&mut req, "Loom release");
        push_u64(&mut req, 1);
        push_u64(&mut req, 0);
        push_u64(&mut req, 12);
        push_i64(&mut req, 100);
        push_str(&mut req, "peer:1");
        push_str(&mut req, "Chat");
        push_str(&mut req, "1");
        req.push(0);
        push_u64(&mut req, 0);
        let sid = answer_id(rank(0, &req)).unwrap();
        let sbytes = find::<Vec<u8>>(sid).unwrap();
        let mut sr = Reader { rest: &sbytes };
        assert_eq!(sr.len(), Some(1));
        assert_eq!(sr.bool(), Some(false));
        assert_eq!(sr.u8(), Some(0));
        assert_eq!(sr.len(), Some(1));
        assert_eq!(sr.str(), Some("loom"));
        assert_eq!(sr.len(), Some(1));
        assert!(answer_id(rank(0, &req[..req.len() - 1])).is_none());
    }

    #[test]
    fn thread_wire_preserves_duplicate_nodes_and_rejects_truncation() {
        let mut req = Vec::new();
        push_str(&mut req, "1");
        push_i64(&mut req, 4);
        push_i64(&mut req, 100);
        push_u64(&mut req, 3);
        for (id, parent, timestamp) in [("1", None, 0), ("2", Some("1"), 4), ("2", Some("1"), 1)] {
            push_str(&mut req, id);
            if let Some(parent) = parent { req.push(1); push_str(&mut req, parent); } else { req.push(0); }
            push_i64(&mut req, timestamp);
        }
        let result = answer_id(thread_tree(0, &req)).unwrap();
        let bytes = find::<Vec<u8>>(result).unwrap();
        let mut r = Reader { rest: &bytes };
        assert_eq!(r.u64(), Some(0));
        assert_eq!(r.len(), Some(3));
        assert_eq!(r.len(), Some(1));
        assert_eq!(r.bool(), Some(false));
        assert_eq!(r.len(), Some(0));
        assert_eq!(r.u64(), Some(u64::MAX));
        assert_eq!(r.len(), Some(0));
        assert_eq!(r.len(), Some(2));
        assert_eq!(r.len(), Some(2));
        assert_eq!(r.len(), Some(2));
        assert_eq!(r.len(), Some(1));
        assert!(answer_id(thread_tree(0, &req[..req.len()-1])).is_none());
        assert!(answer_id(thread_tree(1, &req)).is_none());
    }

}
