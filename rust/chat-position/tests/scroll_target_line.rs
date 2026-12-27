use std::str::SplitAsciiWhitespace;

use telegram_chat_position::*;

struct Fields<'a>(SplitAsciiWhitespace<'a>);

impl Fields<'_> {
    fn next<T: std::str::FromStr>(&mut self) -> T
    where
        T::Err: std::fmt::Debug,
    {
        self.0.next().unwrap().parse().unwrap()
    }

    fn order(&mut self) -> MessageOrder {
        MessageOrder { timestamp: self.next(), namespace: self.next(), id: self.next(), peer: self.next() }
    }
}

pub fn answer(line: &str) -> String {
    let mut fields = Fields(line.split_ascii_whitespace());
    let kind: u8 = fields.next();
    let time_difference = f64::from_bits(fields.next());
    let asked = match kind {
        1 => Some(AskedPosition::KeepInPlace(MessageKey {
            namespace: fields.next(),
            id: fields.next(),
            peer: fields.next(),
        })),
        2 => Some(AskedPosition::Unread),
        3 => Some(AskedPosition::Restore { order: fields.order(), offset: f64::from_bits(fields.next()) }),
        4 => {
            let bound: u8 = fields.next();
            let order = fields.order();
            Some(AskedPosition::At(match bound {
                0 => ScrollAnchor::Message(order),
                1 => ScrollAnchor::LowerBound,
                _ => ScrollAnchor::UpperBound,
            }))
        }
        5 => Some(AskedPosition::Given),
        _ => None,
    };
    let old: Vec<Vec<MessageKey>> = (0..fields.next())
        .map(|_| {
            (0..fields.next())
                .map(|_| MessageKey { namespace: fields.next(), id: fields.next(), peer: fields.next() })
                .collect()
        })
        .collect();
    let rows: Vec<(u8, MessageOrder, bool, Vec<Option<MessageOrder>>)> = (0..fields.next())
        .map(|_| {
            let (row_kind, order, has_message) = (fields.next(), fields.order(), fields.next::<u8>() == 1);
            let album = (0..fields.next())
                .map(|_| {
                    let is_message = fields.next::<u8>() == 1;
                    let order = fields.order();
                    is_message.then_some(order)
                })
                .collect();
            (row_kind, order, has_message, album)
        })
        .collect();
    let old: Vec<&[MessageKey]> = old.iter().map(Vec::as_slice).collect();
    let rows: Vec<ViewRow> = rows
        .iter()
        .map(|(row_kind, order, has_message, album)| ViewRow {
            order: *order,
            is_unread_line: *row_kind == 1,
            has_message: *has_message,
            album,
        })
        .collect();
    let result = resolve_scroll(&old, &rows, time_difference, asked);
    let target = match result.target {
        None => "none".to_string(),
        Some(ScrollTarget::KeepAround { old_row }) => format!("around {old_row}"),
        Some(ScrollTarget::KeepUpper { animated }) => format!("upper {}", u8::from(animated)),
        Some(ScrollTarget::Top { row, offset }) => format!("top {row} {}", offset.to_bits()),
        Some(ScrollTarget::Place { row, album_item }) => {
            format!("place {row} {}", album_item.map_or(-1, |item| item as i64))
        }
        Some(ScrollTarget::Given) => "given".to_string(),
    };
    format!("{target} / {}", result.unread_anchor.map_or(-1, |row| row as i64))
}
