use std::str::SplitAsciiWhitespace;

use telegram_chat_changes::*;

struct Fields<'a>(SplitAsciiWhitespace<'a>);

impl Fields<'_> {
    fn next(&mut self) -> i64 {
        self.0.next().unwrap().parse().unwrap()
    }

    fn head(&mut self) -> [i64; 9] {
        std::array::from_fn(|_| self.next())
    }

    fn entries(&mut self) -> Vec<PatchEntry> {
        (0..self.next())
            .map(|_| {
                let object = self.next() as u64;
                let incoming = self.next() == 1;
                let id = PatchMessageId { peer: self.next(), namespace: self.next() as i32, id: self.next() as i32 };
                let grouping = self.next();
                let stable_id = self.next() as u32;
                let is_read = self.next() == 1;
                let timestamp = self.next() as i32;
                let (location, count) = (self.next() as i32, self.next() as i32);
                let month = self.next();
                PatchEntry {
                    object,
                    incoming,
                    id,
                    grouping_key: (grouping >= 0).then_some(grouping),
                    stable_id,
                    is_read,
                    timestamp,
                    location: (location >= 0).then_some((location, count)),
                    month_location: (month >= 0).then_some(month as i32),
                    author_is_contact: self.next() == 1,
                }
            })
            .collect()
    }
}

pub fn answer(line: &str) -> String {
    let mut fields = Fields(line.split_ascii_whitespace());
    let patches_reads = fields.next() == 1;
    let (old_object, new_object) = (fields.next() as u64, fields.next() as u64);
    let (old_head, new_head) = (fields.head(), fields.head());
    let (old_entries, new_entries) = (fields.entries(), fields.entries());
    let old = PatchView { object: old_object, head: old_head, entries: &old_entries };
    let new = PatchView { object: new_object, head: new_head, entries: &new_entries };
    let candidates = match patch_candidates(&old, &new, patches_reads) {
        None => "none".to_string(),
        Some(found) => {
            let indices: Vec<_> = found.indices.iter().map(usize::to_string).collect();
            let reads: Vec<_> = found
                .reads
                .iter()
                .map(|(id, read)| format!("{}:{}:{}:{}", id.peer, id.namespace, id.id, u8::from(*read)))
                .collect();
            format!("[{}] {{{}}}", indices.join(","), reads.join(","))
        }
    };
    let appended = appended_count(&old, &new).map_or(-1, |count| count as i64);
    format!("{candidates} / {appended}")
}
