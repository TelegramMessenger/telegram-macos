use crate::wire::{Reader, Writer};
use crate::{
    MAXIMUM_APPEND_SAMPLES, MAXIMUM_EVENT_BYTES, MAXIMUM_LANGUAGE_BYTES, MAXIMUM_LANGUAGES, MAXIMUM_LANGUAGES_LENGTH,
    MAXIMUM_MODEL_BYTES, MAXIMUM_PART_BYTES, MAXIMUM_REASON_BYTES, MAXIMUM_THREADS, MAXIMUM_VOICE_DETECTOR_BYTES,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Operation {
    BeginLoad = 1,
    ModelPart,
    FinishLoad,
    Open,
    Append,
    Finish,
    Close,
    Release,
}

impl Operation {
    pub fn new(raw: u32) -> Option<Self> {
        let all = [
            Self::BeginLoad,
            Self::ModelPart,
            Self::FinishLoad,
            Self::Open,
            Self::Append,
            Self::Finish,
            Self::Close,
            Self::Release,
        ];
        all.into_iter().find(|&operation| operation as u32 == raw)
    }

    pub fn maximum_request_bytes(self) -> usize {
        match self {
            Self::BeginLoad | Self::Finish => 12,
            Self::ModelPart => 9 + MAXIMUM_PART_BYTES,
            Self::FinishLoad | Self::Release => 0,
            Self::Open => 12 + MAXIMUM_LANGUAGES_LENGTH,
            Self::Append => 16 + MAXIMUM_APPEND_SAMPLES * 4,
            Self::Close => 8,
        }
    }

    pub fn maximum_reply_bytes(self) -> usize {
        match self {
            Self::FinishLoad => 5 + MAXIMUM_REASON_BYTES.max(MAXIMUM_LANGUAGES * (4 + MAXIMUM_LANGUAGE_BYTES)),
            Self::Append | Self::Finish => 17 + MAXIMUM_EVENT_BYTES,
            _ => 2,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ModelPart {
    Recognizer = 1,
    VoiceDetector,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Request {
    BeginLoad { recognizer_bytes: usize, voice_detector_bytes: usize, threads: i32 },
    ModelPart { part: ModelPart, offset: usize, bytes: Vec<u8> },
    FinishLoad,
    Open { stream: i64, languages: String },
    Append { stream: i64, sequence: u32, samples: Vec<u8> },
    Finish { stream: i64, sequence: u32 },
    Close { stream: i64 },
    Release,
}

impl Request {
    pub fn operation(&self) -> Operation {
        match self {
            Self::BeginLoad { .. } => Operation::BeginLoad,
            Self::ModelPart { .. } => Operation::ModelPart,
            Self::FinishLoad => Operation::FinishLoad,
            Self::Open { .. } => Operation::Open,
            Self::Append { .. } => Operation::Append,
            Self::Finish { .. } => Operation::Finish,
            Self::Close { .. } => Operation::Close,
            Self::Release => Operation::Release,
        }
    }

    pub fn is_valid(&self) -> bool {
        match self {
            Self::BeginLoad { recognizer_bytes, voice_detector_bytes, threads } => {
                (1..=MAXIMUM_MODEL_BYTES).contains(recognizer_bytes)
                    && (1..=MAXIMUM_VOICE_DETECTOR_BYTES).contains(voice_detector_bytes)
                    && (1..=MAXIMUM_THREADS).contains(threads)
            }
            Self::ModelPart { offset, bytes, .. } => {
                *offset <= MAXIMUM_MODEL_BYTES && (1..=MAXIMUM_PART_BYTES).contains(&bytes.len())
            }
            Self::FinishLoad | Self::Release => true,
            Self::Open { stream, languages } => {
                *stream > 0 && (1..=MAXIMUM_LANGUAGES_LENGTH).contains(&languages.len())
            }
            Self::Append { stream, samples, .. } => {
                *stream > 0 && samples.len() % 4 == 0 && (1..=MAXIMUM_APPEND_SAMPLES).contains(&(samples.len() / 4))
            }
            Self::Finish { stream, .. } | Self::Close { stream } => *stream > 0,
        }
    }

    pub fn encode(&self) -> Option<Vec<u8>> {
        self.is_valid().then(|| {
            let mut writer = Writer::default();
            self.write(&mut writer);
            writer.0
        })
    }

    pub fn decode(operation: Operation, data: &[u8]) -> Option<Self> {
        if data.len() > operation.maximum_request_bytes() {
            return None;
        }
        Reader::read(data, |reader| Self::read(operation, reader)).filter(Self::is_valid)
    }

    fn write(&self, writer: &mut Writer) {
        match self {
            Self::BeginLoad { recognizer_bytes, voice_detector_bytes, threads } => {
                writer.count(*recognizer_bytes);
                writer.count(*voice_detector_bytes);
                writer.put(threads.to_be_bytes());
            }
            Self::ModelPart { part, offset, bytes } => {
                writer.put([*part as u8]);
                writer.count(*offset);
                writer.bytes(bytes);
            }
            Self::FinishLoad | Self::Release => {}
            Self::Open { stream, languages } => {
                writer.put(stream.to_be_bytes());
                writer.bytes(languages.as_bytes());
            }
            Self::Append { stream, sequence, samples } => {
                writer.put(stream.to_be_bytes());
                writer.put(sequence.to_be_bytes());
                writer.bytes(samples);
            }
            Self::Finish { stream, sequence } => {
                writer.put(stream.to_be_bytes());
                writer.put(sequence.to_be_bytes());
            }
            Self::Close { stream } => writer.put(stream.to_be_bytes()),
        }
    }

    fn read(operation: Operation, reader: &mut Reader) -> Option<Self> {
        Some(match operation {
            Operation::BeginLoad => Self::BeginLoad {
                recognizer_bytes: reader.word()? as usize,
                voice_detector_bytes: reader.word()? as usize,
                threads: reader.signed()?,
            },
            Operation::ModelPart => {
                let part = match reader.byte()? {
                    1 => ModelPart::Recognizer,
                    2 => ModelPart::VoiceDetector,
                    _ => return None,
                };
                let offset = reader.word()? as usize;
                if offset > MAXIMUM_MODEL_BYTES { return None; }
                let bytes = reader.final_bytes(MAXIMUM_PART_BYTES)?;
                if bytes.is_empty() { return None; }
                Self::ModelPart { part, offset, bytes: bytes.to_vec() }
            }
            Operation::FinishLoad => Self::FinishLoad,
            Operation::Open => {
                let stream = reader.stream()?;
                if stream <= 0 { return None; }
                let languages = std::str::from_utf8(reader.final_bytes(MAXIMUM_LANGUAGES_LENGTH)?).ok()?;
                if languages.is_empty() { return None; }
                Self::Open { stream, languages: languages.to_owned() }
            }
            Operation::Append => {
                let stream = reader.stream()?;
                if stream <= 0 { return None; }
                let sequence = reader.word()?;
                let samples = reader.final_bytes(MAXIMUM_APPEND_SAMPLES * 4)?;
                if samples.is_empty() || samples.len() % 4 != 0 { return None; }
                Self::Append { stream, sequence, samples: samples.to_vec() }
            }
            Operation::Finish => Self::Finish { stream: reader.stream()?, sequence: reader.word()? },
            Operation::Close => Self::Close { stream: reader.stream()? },
            Operation::Release => Self::Release,
        })
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Call {
    pub session: u64,
    pub request: Request,
}

impl Call {
    pub fn decode(operation: Operation, data: &[u8]) -> Option<Self> {
        if data.len() > 8 + operation.maximum_request_bytes() {
            return None;
        }
        Reader::read(data, |reader| {
            let session = reader.long().filter(|&session| session > 0)?;
            Some(Self { session, request: Request::read(operation, reader)? })
        })
        .filter(|call| call.request.is_valid())
    }

    pub fn encode(&self) -> Option<Vec<u8>> {
        self.request.is_valid().then(|| {
            let mut writer = Writer::default();
            writer.put(self.session.to_be_bytes());
            self.request.write(&mut writer);
            writer.0
        })
    }
}
