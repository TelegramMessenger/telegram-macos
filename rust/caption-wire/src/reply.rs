use crate::events::{Event, decode_events, encode_events};
use crate::request::Request;
use crate::wire::{Reader, Writer};
use crate::{MAXIMUM_EVENT_BYTES, MAXIMUM_LANGUAGE_BYTES, MAXIMUM_LANGUAGES, MAXIMUM_REASON_BYTES};
use telegram_characters::cluster_end;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    Malformed = 1,
    Busy,
    ModelMissing,
    StreamUnavailable,
    OutOfOrder,
    ResultTooLarge,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Reply<'a> {
    Accepted,
    Languages(Vec<String>),
    Transcript { stream: i64, sequence: u32, events: Vec<Event<'a>> },
    LoadFailed(String),
    Refused(Refusal),
}

fn shortened(reason: &str) -> &str {
    let mut end = 0;
    while end < reason.len() {
        let next = cluster_end(reason, end);
        if next > MAXIMUM_REASON_BYTES {
            break;
        }
        end = next;
    }
    &reason[..end]
}

impl<'a> Reply<'a> {
    pub fn answers(&self, request: &Request) -> bool {
        match (self, request) {
            (Self::Refused(_), _)
            | (
                Self::Accepted,
                Request::BeginLoad { .. }
                | Request::ModelPart { .. }
                | Request::Open { .. }
                | Request::Close { .. }
                | Request::Release,
            )
            | (Self::LoadFailed(_), Request::FinishLoad) => true,
            (Self::Languages(codes), Request::FinishLoad) => {
                codes.len() <= MAXIMUM_LANGUAGES
                    && codes.iter().all(|code| (1..=MAXIMUM_LANGUAGE_BYTES).contains(&code.len()))
            }
            (
                Self::Transcript { stream, sequence, .. },
                Request::Append { stream: requested, sequence: expected, .. }
                | Request::Finish { stream: requested, sequence: expected },
            ) => stream == requested && sequence == expected,
            _ => false,
        }
    }

    pub fn encode(&self) -> Option<Vec<u8>> {
        let mut writer = Writer::default();
        match self {
            Self::Accepted => writer.put([0]),
            Self::Languages(codes) => {
                writer.put([1]);
                writer.count(codes.len());
                codes.iter().for_each(|code| writer.bytes(code.as_bytes()));
            }
            Self::Transcript { stream, sequence, events } => {
                let body = encode_events(events)?;
                writer.put([2]);
                writer.put(stream.to_be_bytes());
                writer.put(sequence.to_be_bytes());
                writer.bytes(&body);
            }
            Self::LoadFailed(reason) => {
                writer.put([3]);
                writer.bytes(shortened(reason).as_bytes());
            }
            Self::Refused(refusal) => writer.put([4, *refusal as u8]),
        }
        Some(writer.0)
    }

    pub fn decode(data: &'a [u8], request: &Request) -> Option<Self> {
        if data.len() > request.operation().maximum_reply_bytes() {
            return None;
        }
        Reader::read(data, Self::read).filter(|reply| reply.answers(request))
    }

    fn read(reader: &mut Reader<'a>) -> Option<Self> {
        Some(match reader.byte()? {
            0 => Self::Accepted,
            1 => Self::Languages(
                reader.list(MAXIMUM_LANGUAGES, 4, |reader| reader.string(MAXIMUM_LANGUAGE_BYTES).map(str::to_owned))?,
            ),
            2 => {
                let (stream, sequence) = (reader.stream()?, reader.word()?);
                let events = decode_events(reader.bytes(MAXIMUM_EVENT_BYTES)?)?;
                Self::Transcript { stream, sequence, events }
            }
            3 => Self::LoadFailed(reader.string(MAXIMUM_REASON_BYTES)?.to_owned()),
            4 => Self::Refused(match reader.byte()? {
                1 => Refusal::Malformed,
                2 => Refusal::Busy,
                3 => Refusal::ModelMissing,
                4 => Refusal::StreamUnavailable,
                5 => Refusal::OutOfOrder,
                6 => Refusal::ResultTooLarge,
                _ => return None,
            }),
            _ => return None,
        })
    }
}
