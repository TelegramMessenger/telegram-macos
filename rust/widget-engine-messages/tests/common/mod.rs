use telegram_widget_engine_messages::{Event, Input, Reply, ReplyKind};

pub fn round_trip(kind: u16, body: &[u8]) -> Option<Vec<u8>> {
    match kind {
        0 => Input::decode(body)?.encode(),
        21 => Reply::decode(ReplyKind::Flag, body)?.encode(),
        22 => Reply::decode(ReplyKind::Text, body)?.encode(),
        23 => Reply::decode(ReplyKind::Answer, body)?.encode(),
        _ => {
            let (tag, result) = Event::decode(kind, body)?.encode()?;
            assert_eq!(tag, kind);
            Some(result)
        }
    }
}
