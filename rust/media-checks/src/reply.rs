use crate::MAXIMUM_METADATA_STRING_BYTES;
use telegram_media_wire::Kind;

const DONE: i64 = 0;
const WAITING: i64 = 1;
const OPENED: i64 = 2;
const FRAME: i64 = 3;
const AUDIO: i64 = 4;
const ENDED: i64 = 5;
const SOUGHT: i64 = 6;
const PICTURE: i64 = 7;
const FACTS: i64 = 8;
const REJECTED: i64 = 9;
const BUSY: i64 = 10;
const MISSING_TRACK: i64 = 11;
const UNKNOWN_STREAM: i64 = 12;
const ARTWORK: i64 = 13;
const ENCODED: i64 = 14;

pub fn valid_reply(portable: bool, fields: [i64; 10]) -> bool {
    let [command, status, need, info, values, first, bytes, title, performer, surfaces] = fields;
    let Some(kind) = u32::try_from(command).ok().and_then(Kind::new) else { return false };
    let has_text = title != -1 || performer != -1;
    let surface = matches!(status, FRAME | PICTURE) || status == OPENED && values == 9;
    if surfaces != i64::from(surface)
        || !(0..=1).contains(&need)
        || need == 1 && !matches!(status, WAITING | AUDIO)
        || has_text && status != FACTS
        || !(-1..=MAXIMUM_METADATA_STRING_BYTES).contains(&title)
        || !(-1..=MAXIMUM_METADATA_STRING_BYTES).contains(&performer)
        || info != if status == OPENED { 16 } else { 0 }
    {
        return false;
    }
    let empty = values == 0 && bytes == 0;
    let valid = match status {
        WAITING => need == 1 && empty,
        OPENED => match values {
            0 | 9 => bytes == 0,
            2 => bytes > 0,
            _ => false,
        },
        FRAME => values == 9 && bytes == 0,
        AUDIO => values == 2 && bytes > 0,
        PICTURE => values == 3 && bytes == 0,
        FACTS => values > 0 && bytes == 0,
        ARTWORK | ENCODED => values == 0 && bytes > 0,
        BUSY => empty || values == 1 && first == 1 && bytes == 0,
        DONE | ENDED | SOUGHT | REJECTED | MISSING_TRACK | UNKNOWN_STREAM => empty,
        _ => false,
    };
    if !valid {
        return false;
    }

    let timing = status == FACTS && values == 7 && !has_text;
    let metadata = status == FACTS && values == 9;
    let probe = portable && (timing || metadata || status == ARTWORK);
    let pending = portable && matches!(status, WAITING | BUSY);
    match kind {
        Kind::WarmUp | Kind::Release | Kind::Close => status == DONE,
        Kind::Open => matches!(status, WAITING | OPENED | REJECTED | BUSY | MISSING_TRACK),
        Kind::Read => matches!(status, WAITING | FRAME | AUDIO | ENDED | REJECTED | BUSY | UNKNOWN_STREAM),
        Kind::Supply => !matches!(status, DONE | FACTS | ARTWORK | ENCODED) || probe,
        Kind::Seek => matches!(status, WAITING | SOUGHT | REJECTED | BUSY | UNKNOWN_STREAM),
        Kind::FirstFrame => matches!(status, WAITING | PICTURE | REJECTED | BUSY),
        Kind::Timing => pending || status == REJECTED || timing,
        Kind::Metadata => pending || status == REJECTED || metadata,
        Kind::Artwork => pending || matches!(status, REJECTED | ARTWORK),
        Kind::Encode | Kind::Write | Kind::Finish => matches!(status, ENCODED | REJECTED | BUSY | UNKNOWN_STREAM),
    }
}
