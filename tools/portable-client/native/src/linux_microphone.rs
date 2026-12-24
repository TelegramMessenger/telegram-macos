use crate::sound::lock;
use alsa::{
    Direction, PCM, ValueOr,
    pcm::{Access, Format, HwParams},
};
use pulseaudio::protocol::{self, Command, Prop, ProtocolError, PulseError, SourceInfo};
use safer_ffi::{prelude::*, slice};
use std::{
    collections::{BTreeMap, VecDeque},
    env,
    ffi::{CStr, CString},
    io::{self, BufRead, BufReader, ErrorKind},
    net::Shutdown,
    os::unix::net::UnixStream,
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
    thread,
    time::{Duration, Instant},
};

const DENIED: i32 = 1;
const UNAVAILABLE: i32 = 2;
const RATE: u32 = 48_000;
const BLOCK: u32 = 960;
const MAX_BUFFERED: usize = RATE as usize * 2 * 30;
const LARGEST: u32 = 1 << 20;
const COOKIE: usize = 256;
const ANSWER: Duration = Duration::from_secs(5);
const BUSY: Duration = Duration::from_secs(1);

type Changed = extern "C" fn(u32);

#[derive(Default)]
struct Recording {
    samples: VecDeque<u8>,
    connection: Option<UnixStream>,
    lost: bool,
    closed: bool,
}

struct Microphone {
    id: u32,
    changed: Changed,
    recording: Mutex<Recording>,
}

struct Server {
    connection: BufReader<UnixStream>,
    version: u16,
}

enum Input {
    Server(Server, u32),
    Card(PCM),
}

static OPEN: Mutex<BTreeMap<u32, Arc<Microphone>>> = Mutex::new(BTreeMap::new());

fn find(id: u32) -> Option<Arc<Microphone>> {
    lock(&OPEN).get(&id).cloned()
}

fn is_denied(error: &ProtocolError) -> bool {
    match error {
        ProtocolError::ServerError(error) => matches!(error, PulseError::AccessDenied | PulseError::AuthKey),
        ProtocolError::Io(error) => error.kind() == ErrorKind::PermissionDenied,
        _ => false,
    }
}

fn choose(sources: &[SourceInfo], main: Option<&CStr>, number: Option<u32>) -> Option<u32> {
    let is = |source: &SourceInfo, name: &CStr, value: &str| source.props.get_bytes(name) == Some(format!("{value}\0").as_bytes());
    let is_monitor = |source: &SourceInfo| source.monitor_of_sink_index.is_some() || source.monitor_of_sink_name.is_some() || is(source, c"device.class", "monitor");
    let is_wanted = |source: &SourceInfo| match number {
        Some(number) => is(source, c"alsa.card", &(number >> 8).to_string()) && is(source, c"alsa.device", &(number & 0xff).to_string()),
        None => Some(source.name.as_c_str()) == main,
    };
    sources.iter().find(|source| !is_monitor(source) && is_wanted(source)).map(|source| source.index)
}

fn addresses(variable: impl Fn(&str) -> Option<String>) -> Vec<PathBuf> {
    if let Some(servers) = variable("PULSE_SERVER") {
        return servers.split_whitespace().map(|server| server.strip_prefix("unix:").unwrap_or(server)).filter(|server| server.starts_with('/')).map(PathBuf::from).collect();
    }
    let own = variable("PULSE_RUNTIME_PATH").map(|folder| Path::new(&folder).join("native"));
    let usual = variable("XDG_RUNTIME_DIR").map(|folder| Path::new(&folder).join("pulse/native"));
    own.or(usual).into_iter().chain(["/var/run/pulse/native".into()]).collect()
}

fn connect(addresses: &[PathBuf]) -> io::Result<UnixStream> {
    let is_missing = |error: &io::Error| matches!(error.kind(), ErrorKind::NotFound | ErrorKind::ConnectionRefused);
    addresses.iter().map(UnixStream::connect).find(|connection| !connection.as_ref().is_err_and(is_missing)).unwrap_or(Err(ErrorKind::NotFound.into()))
}

fn card(number: Option<u32>) -> String {
    number.map_or("default".into(), |number| format!("plughw:{},{}", number >> 8, number & 0xff))
}

fn failed(error: alsa::Error) -> io::Error {
    io::Error::from_raw_os_error(error.errno())
}

fn open_card(card: &str) -> alsa::Result<PCM> {
    let start = Instant::now();
    let input = loop {
        match PCM::new(card, Direction::Capture, true) {
            Err(error) if failed(error).kind() == ErrorKind::ResourceBusy && start.elapsed() < BUSY => thread::sleep(Duration::from_millis(20)),
            input => break input?,
        }
    };
    let format = HwParams::any(&input)?;
    format.set_access(Access::RWInterleaved)?;
    format.set_format(Format::s16())?;
    format.set_channels(1)?;
    format.set_rate(RATE, ValueOr::Nearest)?;
    format.set_buffer_time_near(500_000, ValueOr::Nearest)?;
    format.set_period_size_near(BLOCK.into(), ValueOr::Nearest)?;
    input.hw_params(&format)?;
    drop(format);
    Ok(input)
}

fn open_server(connection: UnixStream, number: Option<u32>) -> Result<Input, ProtocolError> {
    connection.set_read_timeout(Some(ANSWER))?;
    let mut server = Server { connection: BufReader::new(connection), version: protocol::MAX_VERSION };
    let channel = server.record(number)?;
    server.connection.get_ref().set_read_timeout(None)?;
    Ok(Input::Server(server, channel))
}

fn open(number: Option<u32>) -> Result<Input, ProtocolError> {
    match connect(&addresses(|name| env::var(name).ok())) {
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(Input::Card(open_card(&card(number)).map_err(failed)?)),
        connection => open_server(connection?, number),
    }
}

fn register(id: u32, microphone: Arc<Microphone>) {
    let previous = lock(&OPEN).insert(id, microphone);
    if let Some(previous) = previous {
        previous.close();
    }
}

fn start(id: u32, number: Option<u32>, changed: Changed) -> Result<(), ProtocolError> {
    let input = open(number)?;
    let connection = if let Input::Server(server, _) = &input { Some(server.connection.get_ref().try_clone()?) } else { None };
    let microphone = Arc::new(Microphone { id, changed, recording: Mutex::new(Recording { connection, ..Default::default() }) });
    register(id, microphone.clone());
    thread::Builder::new().name("microphone".into()).spawn(move || microphone.run(input)).inspect_err(|_| drop(lock(&OPEN).remove(&id)))?;
    Ok(())
}

impl Microphone {
    fn close(&self) {
        let mut recording = lock(&self.recording);
        recording.closed = true;
        if let Some(connection) = recording.connection.take() {
            let _ = connection.shutdown(Shutdown::Both);
        }
    }

    fn change(&self, body: impl FnOnce(&mut Recording)) -> bool {
        let mut recording = lock(&self.recording);
        if recording.closed {
            return false;
        }
        body(&mut recording);
        drop(recording);
        (self.changed)(self.id);
        true
    }

    fn run(&self, input: Input) {
        let _ = match input {
            Input::Server(mut server, channel) => self.follow(&mut server.connection, server.version, channel),
            Input::Card(card) => self.follow_card(&card).map_err(|error| failed(error).into()),
        };
        self.change(|recording| recording.lost = true);
    }

    fn follow_card(&self, card: &PCM) -> alsa::Result<()> {
        let (sound, mut samples, mut bytes) = (card.io_i16()?, [0i16; BLOCK as usize], [0u8; BLOCK as usize * 2]);
        loop {
            let count = sound
                .readi(&mut samples)
                .or_else(|error| if failed(error).kind() == ErrorKind::WouldBlock { card.wait(Some(1000)).map(|_| 0) } else { Err(error) })
                .or_else(|error| card.try_recover(error, true).map(|()| 0))?;
            if count == 0 {
                if lock(&self.recording).closed {
                    return Ok(());
                }
                continue;
            }
            for (dst, &sample) in bytes[..count * 2].as_chunks_mut::<2>().0.iter_mut().zip(&samples[..count]) {
                *dst = sample.to_le_bytes();
            }
            if !self.hear_slice(&bytes[..count * 2]) {
                return Ok(());
            }
        }
    }

    fn follow(&self, input: &mut impl BufRead, version: u16, channel: u32) -> Result<(), ProtocolError> {
        let mut message = Vec::new();
        loop {
            let header = protocol::read_descriptor(input)?;
            if header.length > LARGEST {
                return Ok(());
            }
            message.resize(header.length as usize, 0);
            input.read_exact(&mut message)?;
            if header.channel == channel {
                if !self.hear_slice(&message[..message.len() & !1]) {
                    return Ok(());
                }
            } else if header.channel == u32::MAX
                && let Ok((_, Command::RecordStreamKilled(_) | Command::RecordStreamMoved(_))) = Command::read_tag_prefixed(&mut message.as_slice(), version)
            {
                return Ok(());
            }
        }
    }

    fn hear_slice(&self, bytes: &[u8]) -> bool {
        if bytes.is_empty() {
            return !lock(&self.recording).closed;
        }
        self.change(|recording| {
            let keep = if bytes.len() > MAX_BUFFERED { &bytes[bytes.len() - MAX_BUFFERED..] } else { bytes };
            let overflow = recording.samples.len().saturating_add(keep.len()).saturating_sub(MAX_BUFFERED);
            if overflow > 0 {
                let drop_count = (overflow + 1) & !1;
                let clamped = drop_count.min(recording.samples.len());
                recording.samples.drain(..clamped);
            }
            recording.samples.extend(keep);
        })
    }

    fn hear(&self, samples: impl Iterator<Item = u8>) -> bool {
        self.change(|recording| {
            recording.samples.extend(samples);
            if recording.samples.len() > MAX_BUFFERED {
                let overflow = recording.samples.len() - MAX_BUFFERED;
                let drop_count = ((overflow + 1) & !1).min(recording.samples.len());
                recording.samples.drain(..drop_count);
            }
        })
    }
}

impl Server {
    fn ask<T: protocol::CommandReply>(&mut self, command: &Command) -> Result<T, ProtocolError> {
        protocol::write_command_message(self.connection.get_mut(), 0, command, self.version)?;
        Ok(protocol::read_reply_message(&mut self.connection, self.version)?.1)
    }

    fn record(&mut self, number: Option<u32>) -> Result<u32, ProtocolError> {
        let cookie = pulseaudio::cookie_path_from_env().and_then(|path| std::fs::read(path).ok()).filter(|cookie| cookie.len() == COOKIE).unwrap_or(vec![0; COOKIE]);
        let greeting: protocol::AuthReply = self.ask(&Command::Auth(protocol::AuthParams { version: self.version, supports_shm: false, supports_memfd: false, cookie }))?;
        self.version = self.version.min(greeting.version);
        let mut client = protocol::Props::new();
        client.set(Prop::ApplicationName, c"Telegram");
        client.set(Prop::ApplicationProcessId, CString::new(std::process::id().to_string()).unwrap_or_default());
        self.ask::<protocol::SetClientNameReply>(&Command::SetClientName(client))?;
        let sources: Vec<SourceInfo> = self.ask(&Command::GetSourceInfoList)?;
        let main = self.ask::<protocol::ServerInfo>(&Command::GetServerInfo)?.default_source_name;
        let source = choose(&sources, main.as_deref(), number).ok_or(ProtocolError::ServerError(PulseError::NoEntity))?;
        let stream: protocol::CreateRecordStreamReply = self.ask(&Command::CreateRecordStream(protocol::RecordStreamParams {
            sample_spec: protocol::SampleSpec { format: protocol::SampleFormat::S16Le, channels: 1, sample_rate: RATE },
            channel_map: protocol::ChannelMap::mono(),
            source_index: Some(source),
            buffer_attr: protocol::stream::BufferAttr { fragment_size: BLOCK * 2, ..Default::default() },
            flags: protocol::stream::StreamFlags { no_move: true, adjust_latency: true, ..Default::default() },
            ..Default::default()
        }))?;
        Ok(stream.channel)
    }
}

#[ffi_export]
pub fn client_microphone_open(id: u32, number: i32, changed: Changed) -> i32 {
    match start(id, u32::try_from(number).ok(), changed) {
        Ok(()) => 0,
        Err(error) if is_denied(&error) => DENIED,
        Err(_) => UNAVAILABLE,
    }
}

#[ffi_export]
pub fn client_microphone_read(id: u32, mut samples: slice::Mut<'_, u8>) -> isize {
    let Some(microphone) = find(id) else { return 0 };
    let mut recording = lock(&microphone.recording);
    let count = samples.len().min(recording.samples.len());
    let (front, back) = recording.samples.as_slices();
    let first = count.min(front.len());
    samples[..first].copy_from_slice(&front[..first]);
    if first < count {
        samples[first..count].copy_from_slice(&back[..count - first]);
    }
    recording.samples.drain(..count);
    if count == 0 && recording.lost { -1 } else { count as isize }
}

#[ffi_export]
pub fn client_microphone_close(id: u32) {
    let Some(microphone) = lock(&OPEN).remove(&id) else { return };
    microphone.close();
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::net::UnixListener;

    extern "C" fn ignore(_: u32) {}

    fn microphone() -> Microphone {
        Microphone { id: 1, changed: ignore, recording: Mutex::default() }
    }

    fn source(index: u32, name: &CStr, properties: &[(&CStr, &[u8])]) -> SourceInfo {
        let mut source = SourceInfo { index, name: name.into(), ..Default::default() };
        properties.iter().for_each(|(name, value)| source.props.set_bytes(*name, *value));
        source
    }

    fn data(channel: u32, samples: &[i16]) -> Vec<u8> {
        let header = protocol::Descriptor { length: samples.len() as u32 * 2, channel, offset: 0, flags: protocol::DescriptorFlags::empty() };
        let mut bytes = Vec::new();
        protocol::write_descriptor(&mut bytes, &header).unwrap();
        bytes.extend(samples.iter().flat_map(|sample| sample.to_le_bytes()));
        bytes
    }

    fn notice(command: Command) -> Vec<u8> {
        let mut bytes = Vec::new();
        protocol::write_command_message(&mut bytes, u32::MAX, &command, protocol::MAX_VERSION).unwrap();
        bytes
    }

    fn follow(messages: &[Vec<u8>]) -> (Vec<i16>, usize) {
        let (microphone, bytes) = (microphone(), messages.concat());
        let mut input = bytes.as_slice();
        microphone.follow(&mut input, protocol::MAX_VERSION, 5).unwrap();
        let samples = lock(&microphone.recording).samples.make_contiguous().as_chunks().0.iter().copied().map(i16::from_le_bytes).collect();
        (samples, input.len())
    }

    #[test]
    fn a_monitor_of_the_speakers_is_never_a_microphone() {
        let speakers = [
            SourceInfo { monitor_of_sink_index: Some(0), ..source(1, c"a", &[(c"alsa.card", b"0\0"), (c"alsa.device", b"0\0")]) },
            SourceInfo { monitor_of_sink_name: Some(c"sink".into()), ..source(2, c"a", &[]) },
            source(3, c"a", &[(c"device.class", b"monitor\0")]),
        ];
        assert_eq!(choose(&speakers, Some(c"a"), None), None);
        assert_eq!(choose(&speakers, Some(c"a"), Some(0)), None);
        assert_eq!(choose(&[&speakers[..], &[source(4, c"b", &[])]].concat(), Some(c"a"), None), None);
    }

    #[test]
    fn a_chosen_microphone_is_found_by_its_card_and_device() {
        let sources = [source(1, c"a", &[(c"alsa.card", b"1\0"), (c"alsa.device", b"0\0")]), source(2, c"b", &[(c"alsa.card", b"1\0"), (c"alsa.device", b"3\0")])];
        assert_eq!(choose(&sources, Some(c"a"), Some(1 << 8 | 3)), Some(2));
        assert_eq!(choose(&sources, Some(c"a"), Some(3 << 8 | 1)), None);
        assert_eq!(choose(&sources, Some(c"b"), None), Some(2));
        assert_eq!(choose(&sources, None, None), None);
    }

    #[test]
    fn samples_stay_in_order_until_the_stream_is_killed_or_moved() {
        let moved = protocol::RecordStreamMovedParams {
            stream_index: 5,
            device_index: 1,
            device_name: c"monitor".into(),
            device_suspended: false,
            buffer_attr: Default::default(),
            configured_source_latency: 0,
        };
        for last in [Command::RecordStreamKilled(5), Command::RecordStreamMoved(moved)] {
            let messages = [data(5, &[1, -2]), notice(Command::Started(5)), data(6, &[9]), data(5, &[3, i16::MIN]), notice(last), data(5, &[4])];
            assert_eq!(follow(&messages), (vec![1, -2, 3, i16::MIN], messages[5].len()));
        }
    }

    #[test]
    fn a_message_that_is_too_large_ends_the_recording() {
        let mut header = data(5, &[]);
        header[..4].copy_from_slice(&(LARGEST + 1).to_be_bytes());
        assert_eq!(follow(&[header]), (vec![], 0));
    }

    #[test]
    fn a_closed_recording_hears_nothing() {
        let microphone = microphone();
        assert!(microphone.hear([1].into_iter()));
        lock(&microphone.recording).closed = true;
        assert!(!microphone.hear([2].into_iter()));
        assert_eq!(lock(&microphone.recording).samples, [1]);
    }

    #[test]
    fn a_card_is_read_until_the_recording_is_closed_in_its_own_callback() {
        let microphone = Arc::new(Microphone { id: u32::MAX, changed: client_microphone_close, recording: Mutex::default() });
        lock(&OPEN).insert(microphone.id, microphone.clone());
        microphone.follow_card(&open_card("null").unwrap()).unwrap();
        assert_eq!(lock(&microphone.recording).samples, [0; BLOCK as usize * 2]);
        assert_eq!(open_card(&card(Some(31 << 8))).map(|_| ()).map_err(failed).unwrap_err().kind(), ErrorKind::NotFound);
        assert_eq!([None, Some(1 << 8 | 3)].map(card), ["default", "plughw:1,3"]);
    }

    #[test]
    fn the_last_sound_is_read_before_the_loss() {
        let recording = Recording { samples: [1, 2, 3, 4, 5, 6].into(), lost: true, ..Default::default() };
        lock(&OPEN).insert(0, Arc::new(Microphone { id: 0, changed: ignore, recording: Mutex::new(recording) }));
        let mut samples = [0; 4];
        let mut read = || (client_microphone_read(0, (&mut samples[..]).into()), samples);
        assert_eq!([read(), read(), read()], [(4, [1, 2, 3, 4]), (2, [5, 6, 3, 4]), (-1, [5, 6, 3, 4])]);
        client_microphone_close(0);
        assert_eq!(client_microphone_read(0, (&mut samples[..]).into()), 0);
    }

    #[test]
    fn a_server_is_looked_for_where_its_own_library_looks() {
        let found = |variables: &[(&str, &str)]| addresses(|name| variables.iter().find(|variable| variable.0 == name).map(|variable| variable.1.into()));
        let (own, usual) = (("PULSE_RUNTIME_PATH", "/own"), ("XDG_RUNTIME_DIR", "/run/user/1"));
        assert_eq!(found(&[usual]), [Path::new("/run/user/1/pulse/native"), Path::new("/var/run/pulse/native")]);
        assert_eq!(found(&[usual, own]), [Path::new("/own/native"), Path::new("/var/run/pulse/native")]);
        assert_eq!(found(&[usual, own, ("PULSE_SERVER", "unix:/a tcp:b:4713 /c")]), [Path::new("/a"), Path::new("/c")]);
    }

    #[test]
    fn a_missing_server_is_passed_over_and_a_refusing_one_is_not() {
        let folder = env::temp_dir().join(format!("microphone-{}", std::process::id()));
        std::fs::create_dir(&folder).unwrap();
        let [none, gone, here] = ["none", "gone", "here"].map(|name| folder.join(name));
        drop(UnixListener::bind(&gone).unwrap());
        let _server = UnixListener::bind(&here).unwrap();
        assert!(connect(&[none.clone(), gone.clone(), here.clone()]).is_ok());
        assert_eq!(connect(&[none, gone]).unwrap_err().kind(), ErrorKind::NotFound);
        assert_eq!(connect(&[here.join("inside"), here]).unwrap_err().kind(), ErrorKind::NotADirectory);
        std::fs::remove_dir_all(folder).unwrap();
    }

    #[test]
    fn a_server_that_never_answers_is_given_up() {
        let (connection, _server) = UnixStream::pair().unwrap();
        assert!(!is_denied(&open_server(connection, None).map(|_| ()).unwrap_err()));
    }

    #[test]
    fn a_refusal_is_told_from_every_other_failure() {
        let failed = |kind: ErrorKind| ProtocolError::Io(kind.into());
        assert!([ProtocolError::ServerError(PulseError::AccessDenied), ProtocolError::ServerError(PulseError::AuthKey), failed(ErrorKind::PermissionDenied)].iter().all(is_denied));
        assert!(![ProtocolError::ServerError(PulseError::NoEntity), ProtocolError::Timeout, failed(ErrorKind::NotFound), failed(ErrorKind::WouldBlock)].iter().any(is_denied));
    }

    #[test]
    fn buffered_samples_are_capped_and_empty_writes_skip_callback() {
        static CALLS: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
        extern "C" fn count_call(_: u32) {
            CALLS.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        }
        let microphone = Microphone { id: 91, changed: count_call, recording: Mutex::default() };
        assert!(microphone.hear_slice(&[]));
        assert_eq!(CALLS.load(std::sync::atomic::Ordering::Relaxed), 0);
        let chunk = vec![0x11u8; MAX_BUFFERED / 2];
        assert!(microphone.hear_slice(&chunk));
        assert!(microphone.hear_slice(&chunk));
        assert!(microphone.hear_slice(&[0xaa, 0xbb, 0xcc, 0xdd]));
        let recording = lock(&microphone.recording);
        assert_eq!(recording.samples.len(), MAX_BUFFERED);
        assert_eq!(recording.samples.len() % 2, 0);
        assert_eq!(recording.samples.back().copied(), Some(0xdd));
        assert_eq!(CALLS.load(std::sync::atomic::Ordering::Relaxed), 3);
    }

    #[test]
    fn bulk_read_matches_across_wrapped_ring_buffer() {
        let mut deque = VecDeque::with_capacity(8);
        deque.extend([1u8, 2, 3, 4, 5, 6]);
        deque.drain(..4);
        deque.extend([7u8, 8, 9, 10, 11, 12]);
        assert!(!deque.as_slices().1.is_empty());
        let id = 92;
        lock(&OPEN).insert(id, Arc::new(Microphone { id, changed: ignore, recording: Mutex::new(Recording { samples: deque, ..Default::default() }) }));
        let mut out = [0u8; 8];
        assert_eq!(client_microphone_read(id, (&mut out[..]).into()), 8);
        assert_eq!(out, [5, 6, 7, 8, 9, 10, 11, 12]);
        client_microphone_close(id);
    }

    #[test]
    fn replacing_microphone_id_closes_previous_recording() {
        let id = 93;
        let first = Arc::new(Microphone { id, changed: ignore, recording: Mutex::default() });
        let second = Arc::new(Microphone { id, changed: ignore, recording: Mutex::default() });
        register(id, first.clone());
        register(id, second.clone());
        assert!(lock(&first.recording).closed);
        assert!(!first.hear_slice(&[1, 2]));
        assert!(!lock(&second.recording).closed);
        client_microphone_close(id);
    }
}
