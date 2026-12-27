#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct MessageKey {
    pub namespace: i32,
    pub id: i32,
    pub peer: i64,
}

#[derive(Clone, Copy, Debug, Eq, Ord, PartialEq, PartialOrd)]
pub struct MessageOrder {
    pub timestamp: i32,
    pub namespace: i32,
    pub id: i32,
    pub peer: i64,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum ScrollAnchor {
    Message(MessageOrder),
    LowerBound,
    UpperBound,
}

impl ScrollAnchor {
    fn reaches(self, row: MessageOrder) -> bool {
        match self {
            Self::Message(index) => index <= row,
            Self::LowerBound => true,
            Self::UpperBound => false,
        }
    }

    fn passed(self, row: MessageOrder) -> bool {
        match self {
            Self::Message(index) => row < index,
            Self::LowerBound => false,
            Self::UpperBound => true,
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct ViewRow<'a> {
    pub order: MessageOrder,
    pub is_unread_line: bool,
    pub has_message: bool,
    pub album: &'a [Option<MessageOrder>],
}

#[derive(Clone, Copy, Debug)]
pub enum AskedPosition {
    KeepInPlace(MessageKey),
    Unread,
    Restore { order: MessageOrder, offset: f64 },
    At(ScrollAnchor),
    Given,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum ScrollTarget {
    KeepAround { old_row: usize },
    KeepUpper { animated: bool },
    Top { row: usize, offset: f64 },
    Place { row: usize, album_item: Option<usize> },
    Given,
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct ResolvedScroll {
    pub target: Option<ScrollTarget>,
    pub unread_anchor: Option<usize>,
}

fn shifted(order: MessageOrder, time_difference: f64) -> MessageOrder {
    let adjusted = f64::from(order.timestamp) - time_difference;
    let timestamp = if adjusted.is_nan() { i32::MIN } else { adjusted as i32 };
    MessageOrder { timestamp, ..order }
}

pub fn resolve_scroll(
    old_rows: &[&[MessageKey]],
    rows: &[ViewRow<'_>],
    time_difference: f64,
    asked: Option<AskedPosition>,
) -> ResolvedScroll {
    let mut unread_anchor = None;
    let target = match asked {
        None => None,
        Some(AskedPosition::KeepInPlace(message)) => {
            Some(match old_rows.iter().position(|messages| messages.contains(&message)) {
                Some(old_row) => ScrollTarget::KeepAround { old_row },
                None => ScrollTarget::KeepUpper { animated: false },
            })
        }
        Some(AskedPosition::Unread) => {
            let mut line = None;
            for (index, row) in rows.iter().enumerate() {
                if row.is_unread_line {
                    line = Some(ScrollTarget::Top { row: index, offset: 0.0 });
                    break;
                }
                if row.has_message {
                    unread_anchor = Some(index);
                }
            }
            line.or(Some(ScrollTarget::KeepUpper { animated: true }))
        }
        Some(AskedPosition::Restore { order, offset }) => {
            let order = shifted(order, time_difference);
            rows.iter()
                .position(|row| row.order >= order)
                .or_else(|| rows.iter().rposition(|row| row.order < order))
                .map(|row| ScrollTarget::Top { row, offset })
        }
        Some(AskedPosition::At(anchor)) => {
            let anchor = match anchor {
                ScrollAnchor::Message(order) => ScrollAnchor::Message(shifted(order, time_difference)),
                bound => bound,
            };
            match rows.iter().position(|row| anchor.reaches(row.order)) {
                Some(row) => {
                    let album_item = rows[row].album.iter().position(|item| {
                        item.is_some_and(|order| anchor == ScrollAnchor::Message(shifted(order, time_difference)))
                    });
                    Some(ScrollTarget::Place { row, album_item })
                }
                None => rows
                    .iter()
                    .rposition(|row| anchor.passed(row.order))
                    .map(|row| ScrollTarget::Place { row, album_item: None }),
            }
        }
        Some(AskedPosition::Given) => Some(ScrollTarget::Given),
    };
    ResolvedScroll { target, unread_anchor }
}
