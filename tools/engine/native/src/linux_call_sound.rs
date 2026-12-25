use crate::{
    linux_microphone::{ANSWER, Server, addresses, connect, is_denied},
    linux_output::is_served,
    sound::lock,
};
use pulseaudio::protocol::{self, ClientInfo, Command, Prop, ProtocolError, SinkInputInfo, SubscriptionEvent, SubscriptionEventFacility, SubscriptionMask};
use safer_ffi::{prelude::*, slice};
use std::{
    collections::{BTreeMap, BTreeSet, VecDeque},
    env,
    io::{BufRead, BufReader, Read},
    net::Shutdown,
    os::unix::net::UnixStream,
    sync::{Arc, Condvar, Mutex},
    thread,
    time::{Duration, Instant},
};

const DENIED: i32 = 1;
const UNAVAILABLE: i32 = 2;
const RATE: u32 = 48_000;
const CHANNELS: usize = 2;
const FRAME_BYTES: usize = CHANNELS * 4;
const PACE_FRAMES: usize = 480;
const PACE_INTERVAL: Duration = Duration::from_millis(10);
const FRAGMENT_BYTES: u32 = (PACE_FRAMES * FRAME_BYTES) as u32;
const MAX_QUEUED_FLOATS: usize = RATE as usize * CHANNELS;
const LARGEST: u32 = 1 << 20;

struct InputStream {
    samples: VecDeque<f32>,
    remainder: Vec<u8>,
    connection: Option<UnixStream>,
}

impl InputStream {
    fn new(connection: Option<UnixStream>) -> Self {
        Self { samples: VecDeque::new(), remainder: Vec::with_capacity(FRAME_BYTES), connection }
    }

    fn push_bytes(&mut self, bytes: &[u8]) -> usize {
        if bytes.is_empty() {
            return 0;
        }
        let mut added = 0usize;
        let mut slice = bytes;
        if !self.remainder.is_empty() {
            let need = FRAME_BYTES - self.remainder.len();
            if slice.len() < need {
                self.remainder.extend_from_slice(slice);
                return 0;
            }
            self.remainder.extend_from_slice(&slice[..need]);
            let frame = [
                sanitize(f32::from_le_bytes(self.remainder[0..4].try_into().unwrap())),
                sanitize(f32::from_le_bytes(self.remainder[4..8].try_into().unwrap())),
            ];
            self.push_frame(frame);
            self.remainder.clear();
            slice = &slice[need..];
            added += 1;
        }
        let whole = slice.len() / FRAME_BYTES * FRAME_BYTES;
        for chunk in slice[..whole].chunks_exact(FRAME_BYTES) {
            let left = sanitize(f32::from_le_bytes(chunk[0..4].try_into().unwrap()));
            let right = sanitize(f32::from_le_bytes(chunk[4..8].try_into().unwrap()));
            self.push_frame([left, right]);
            added += 1;
        }
        if whole < slice.len() {
            self.remainder.extend_from_slice(&slice[whole..]);
        }
        added
    }

    fn push_frame(&mut self, frame: [f32; CHANNELS]) {
        if self.samples.len() + CHANNELS > MAX_QUEUED_FLOATS {
            let drop_count = self.samples.len() + CHANNELS - MAX_QUEUED_FLOATS;
            self.samples.drain(..drop_count);
        }
        self.samples.push_back(frame[0]);
        self.samples.push_back(frame[1]);
    }
}

#[derive(Default)]
struct State {
    streams: BTreeMap<u32, InputStream>,
    watcher: Option<UnixStream>,
    lost: bool,
    closed: bool,
}

impl State {
    fn has_samples(&self) -> bool {
        self.streams.values().any(|stream| stream.samples.len() >= CHANNELS)
    }

    fn drain_mixed(&mut self, out: &mut [f32]) -> usize {
        let max_frames = out.len() / CHANNELS;
        let frames = self
            .streams
            .values()
            .map(|stream| stream.samples.len() / CHANNELS)
            .max()
            .unwrap_or(0)
            .min(max_frames);
        if frames == 0 {
            return 0;
        }
        let samples = frames * CHANNELS;
        out[..samples].fill(0.0);
        let mut active = 0usize;
        for stream in self.streams.values_mut() {
            let take = (stream.samples.len() / CHANNELS).min(frames) * CHANNELS;
            if take == 0 {
                continue;
            }
            active += 1;
            for (dst, src) in out[..take].iter_mut().zip(stream.samples.drain(..take)) {
                *dst += src;
            }
        }
        if active > 1 {
            for sample in &mut out[..samples] {
                *sample = sanitize(*sample);
            }
        }
        frames
    }
}

struct CallSound {
    pid: u32,
    state: Mutex<State>,
    ready: Condvar,
}

static OPEN: Mutex<BTreeMap<u32, Arc<CallSound>>> = Mutex::new(BTreeMap::new());

fn find(id: u32) -> Option<Arc<CallSound>> {
    lock(&OPEN).get(&id).cloned()
}

fn sanitize(sample: f32) -> f32 {
    if sample.is_finite() { sample.clamp(-1.0, 1.0) } else { 0.0 }
}

fn matches_pid(props: &protocol::Props, pid_bytes: &[u8]) -> bool {
    props.get_bytes(c"application.process.id").is_some_and(|raw| raw.strip_suffix(b"\0").unwrap_or(raw) == pid_bytes)
}

fn select_own_sink_inputs(inputs: &[SinkInputInfo], clients: &[ClientInfo], pid: u32) -> BTreeSet<u32> {
    let pid_bytes = pid.to_string().into_bytes();
    let own_clients: BTreeSet<u32> = clients.iter().filter(|client| matches_pid(&client.props, &pid_bytes)).map(|client| client.index).collect();
    inputs
        .iter()
        .filter(|input| matches_pid(&input.props, &pid_bytes) || input.client_index.is_some_and(|index| own_clients.contains(&index)))
        .map(|input| input.index)
        .collect()
}

fn matters(event: &SubscriptionEvent) -> bool {
    event.event_facility == SubscriptionEventFacility::SinkInput
}

fn server() -> Result<Server, ProtocolError> {
    let connection = connect(&addresses(|name| env::var(name).ok()))?;
    connection.set_read_timeout(Some(ANSWER))?;
    let mut server = Server { connection: BufReader::new(connection), version: protocol::MAX_VERSION };
    server.login()?;
    Ok(server)
}

fn query_own_sink_inputs(pid: u32) -> Result<BTreeSet<u32>, ProtocolError> {
    let mut server = server()?;
    let clients: Vec<ClientInfo> = server.ask(&Command::GetClientInfoList)?;
    let inputs: Vec<SinkInputInfo> = server.ask(&Command::GetSinkInputInfoList)?;
    Ok(select_own_sink_inputs(&inputs, &clients, pid))
}

fn record_stream_params(sink_input_index: u32) -> protocol::RecordStreamParams {
    let mut props = protocol::Props::new();
    props.set(Prop::MediaName, c"Telegram Call Sound");
    protocol::RecordStreamParams {
        sample_spec: protocol::SampleSpec { format: protocol::SampleFormat::Float32Le, channels: CHANNELS as u8, sample_rate: RATE },
        channel_map: protocol::ChannelMap::stereo(),
        direct_on_input_index: Some(sink_input_index),
        buffer_attr: protocol::stream::BufferAttr { max_length: u32::MAX, fragment_size: FRAGMENT_BYTES, ..Default::default() },
        flags: protocol::stream::StreamFlags { no_move: true, adjust_latency: true, ..Default::default() },
        props,
        ..Default::default()
    }
}

fn open_sink_input_record(sink_input_index: u32) -> Result<(Server, u32), ProtocolError> {
    let mut server = server()?;
    let reply: protocol::CreateRecordStreamReply = server.ask(&Command::CreateRecordStream(record_stream_params(sink_input_index)))?;
    server.connection.get_ref().set_read_timeout(None)?;
    Ok((server, reply.channel))
}

impl CallSound {
    fn sync_streams(self: &Arc<Self>, wanted: &BTreeSet<u32>) {
        let (to_open, to_close): (Vec<u32>, Vec<UnixStream>) = {
            let mut state = lock(&self.state);
            if state.closed || state.lost {
                return;
            }
            let gone: Vec<u32> = state.streams.keys().copied().filter(|idx| !wanted.contains(idx)).collect();
            let mut sockets = Vec::new();
            for idx in gone {
                if let Some(mut stream) = state.streams.remove(&idx)
                    && let Some(connection) = stream.connection.take()
                {
                    sockets.push(connection);
                }
            }
            let missing = wanted.iter().copied().filter(|idx| !state.streams.contains_key(idx)).collect();
            (missing, sockets)
        };
        for socket in to_close {
            let _ = socket.shutdown(Shutdown::Both);
        }
        for sink_input_index in to_open {
            let Ok((server, channel)) = open_sink_input_record(sink_input_index) else { continue };
            let Ok(hangup) = server.connection.get_ref().try_clone() else { continue };
            {
                let mut state = lock(&self.state);
                if state.closed || state.lost || state.streams.contains_key(&sink_input_index) {
                    let _ = hangup.shutdown(Shutdown::Both);
                    continue;
                }
                state.streams.insert(sink_input_index, InputStream::new(Some(hangup)));
            }
            let sound = self.clone();
            if thread::Builder::new().name("call-sound-in".into()).spawn(move || sound.run_stream(sink_input_index, server, channel)).is_err() {
                let mut state = lock(&self.state);
                if let Some(mut stream) = state.streams.remove(&sink_input_index)
                    && let Some(socket) = stream.connection.take()
                {
                    let _ = socket.shutdown(Shutdown::Both);
                }
            }
        }
    }

    fn run_stream(&self, sink_input_index: u32, mut server: Server, channel: u32) {
        let _ = self.follow_stream(sink_input_index, &mut server.connection, server.version, channel);
        let mut state = lock(&self.state);
        if let Some(mut stream) = state.streams.remove(&sink_input_index)
            && let Some(socket) = stream.connection.take()
        {
            let _ = socket.shutdown(Shutdown::Both);
        }
        self.ready.notify_all();
    }

    fn follow_stream(&self, sink_input_index: u32, input: &mut impl BufRead, version: u16, channel: u32) -> Result<(), ProtocolError> {
        let mut message = Vec::new();
        loop {
            let header = protocol::read_descriptor(input)?;
            if header.length > LARGEST {
                return Ok(());
            }
            message.resize(header.length as usize, 0);
            input.read_exact(&mut message)?;
            if header.channel == channel {
                let mut state = lock(&self.state);
                if state.closed || state.lost {
                    return Ok(());
                }
                let Some(stream) = state.streams.get_mut(&sink_input_index) else { return Ok(()) };
                if stream.push_bytes(&message) > 0 {
                    self.ready.notify_all();
                }
            } else if header.channel == u32::MAX
                && let Ok((_, Command::RecordStreamKilled(_) | Command::RecordStreamMoved(_))) = Command::read_tag_prefixed(&mut message.as_slice(), version)
            {
                return Ok(());
            }
        }
    }

    fn watch(self: Arc<Self>, mut server: Server) {
        let mut message = Vec::new();
        while let Ok(header) = protocol::read_descriptor(&mut server.connection) {
            if header.length > LARGEST {
                break;
            }
            message.resize(header.length as usize, 0);
            if server.connection.read_exact(&mut message).is_err() {
                break;
            }
            let Ok((_, Command::SubscribeEvent(event))) = Command::read_tag_prefixed(&mut message.as_slice(), server.version) else { continue };
            if !matters(&event) {
                continue;
            }
            if let Ok(wanted) = query_own_sink_inputs(self.pid) {
                self.sync_streams(&wanted);
            }
        }
        let sockets: Vec<UnixStream> = {
            let mut state = lock(&self.state);
            state.lost = true;
            let mut sockets = Vec::new();
            for stream in state.streams.values_mut() {
                if let Some(socket) = stream.connection.take() {
                    sockets.push(socket);
                }
            }
            self.ready.notify_all();
            sockets
        };
        for socket in sockets {
            let _ = socket.shutdown(Shutdown::Both);
        }
    }

    fn read(&self, out: &mut [f32], wait: Duration) -> isize {
        if out.len() < CHANNELS {
            return -1;
        }
        let deadline = Instant::now() + wait;
        let mut state = lock(&self.state);
        loop {
            if state.closed {
                return -1;
            }
            if state.has_samples() {
                return state.drain_mixed(out) as isize;
            }
            if state.lost {
                return -1;
            }
            if wait.is_zero() {
                return 0;
            }
            let now = Instant::now();
            if now >= deadline {
                return 0;
            }
            let step = (deadline - now).min(PACE_INTERVAL);
            let (guard, timeout) = self.ready.wait_timeout(state, step).unwrap_or_else(|e| e.into_inner());
            state = guard;
            if state.closed {
                return -1;
            }
            if state.has_samples() {
                return state.drain_mixed(out) as isize;
            }
            if state.lost {
                return -1;
            }
            if timeout.timed_out() && step >= PACE_INTERVAL {
                let frames = PACE_FRAMES.min(out.len() / CHANNELS);
                out[..frames * CHANNELS].fill(0.0);
                return frames as isize;
            }
        }
    }

    fn close(&self) {
        let sockets: Vec<UnixStream> = {
            let mut state = lock(&self.state);
            state.closed = true;
            let mut sockets = Vec::new();
            if let Some(watcher) = state.watcher.take() {
                sockets.push(watcher);
            }
            for stream in state.streams.values_mut() {
                if let Some(socket) = stream.connection.take() {
                    sockets.push(socket);
                }
            }
            state.streams.clear();
            self.ready.notify_all();
            sockets
        };
        for socket in sockets {
            let _ = socket.shutdown(Shutdown::Both);
        }
    }
}

fn start(id: u32) -> Result<(), ProtocolError> {
    let mut server = server()?;
    let pid = std::process::id();
    let clients: Vec<ClientInfo> = server.ask(&Command::GetClientInfoList)?;
    let inputs: Vec<SinkInputInfo> = server.ask(&Command::GetSinkInputInfoList)?;
    let initial = select_own_sink_inputs(&inputs, &clients, pid);
    protocol::write_command_message(server.connection.get_mut(), 0, &Command::Subscribe(SubscriptionMask::SINK_INPUT), server.version)?;
    server.connection.get_ref().set_read_timeout(None)?;
    let watcher = server.connection.get_ref().try_clone()?;
    let sound = Arc::new(CallSound { pid, state: Mutex::new(State { watcher: Some(watcher), ..Default::default() }), ready: Condvar::new() });
    if let Some(previous) = lock(&OPEN).insert(id, sound.clone()) {
        previous.close();
    }
    sound.sync_streams(&initial);
    let watch_sound = sound.clone();
    if let Err(error) = thread::Builder::new().name("call-sound".into()).spawn(move || watch_sound.watch(server)) {
        lock(&OPEN).remove(&id);
        sound.close();
        return Err(error.into());
    }
    Ok(())
}

#[ffi_export]
pub fn client_call_sound_served() -> bool {
    is_served(&addresses(|name| env::var(name).ok()))
}

#[ffi_export]
pub fn client_call_sound_open(id: u32) -> i32 {
    match start(id) {
        Ok(()) => 0,
        Err(error) if is_denied(&error) => DENIED,
        Err(_) => UNAVAILABLE,
    }
}

#[ffi_export]
pub fn client_call_sound_read(id: u32, mut samples: slice::Mut<'_, f32>, wait_ms: u32) -> isize {
    let Some(sound) = find(id) else { return -1 };
    sound.read(&mut samples, Duration::from_millis(u64::from(wait_ms)))
}

#[ffi_export]
pub fn client_call_sound_close(id: u32) {
    if let Some(sound) = lock(&OPEN).remove(&id) {
        sound.close();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CStr;

    fn sink_input(index: u32, client_index: Option<u32>, properties: &[(&CStr, &[u8])]) -> SinkInputInfo {
        let mut info = SinkInputInfo { index, client_index, ..Default::default() };
        for (name, value) in properties {
            info.props.set_bytes(*name, *value);
        }
        info
    }

    fn client(index: u32, properties: &[(&CStr, &[u8])]) -> ClientInfo {
        let mut info = ClientInfo { index, ..Default::default() };
        for (name, value) in properties {
            info.props.set_bytes(*name, *value);
        }
        info
    }

    fn f32_packet(channel: u32, samples: &[f32]) -> Vec<u8> {
        let raw: Vec<u8> = samples.iter().flat_map(|sample| sample.to_le_bytes()).collect();
        let header = protocol::Descriptor { length: raw.len() as u32, channel, offset: 0, flags: protocol::DescriptorFlags::empty() };
        let mut bytes = Vec::new();
        protocol::write_descriptor(&mut bytes, &header).unwrap();
        bytes.extend_from_slice(&raw);
        bytes
    }

    fn notice(command: Command) -> Vec<u8> {
        let mut bytes = Vec::new();
        protocol::write_command_message(&mut bytes, u32::MAX, &command, protocol::MAX_VERSION).unwrap();
        bytes
    }

    #[test]
    fn only_sink_inputs_of_this_process_are_selected() {
        let clients = [
            client(10, &[(c"application.process.id", b"4242\0")]),
            client(11, &[(c"application.process.id", b"9999\0")]),
            client(12, &[]),
        ];
        let inputs = [
            sink_input(1, Some(10), &[]),
            sink_input(2, Some(11), &[]),
            sink_input(3, Some(12), &[(c"application.process.id", b"4242\0")]),
            sink_input(4, None, &[(c"application.process.id", b"4242")]),
            sink_input(5, Some(12), &[(c"application.process.id", b"42420\0")]),
            sink_input(6, None, &[]),
        ];
        assert_eq!(select_own_sink_inputs(&inputs, &clients, 4242), BTreeSet::from([1, 3, 4]));
        assert_eq!(select_own_sink_inputs(&inputs, &clients, 7777), BTreeSet::new());
    }

    #[test]
    fn decodes_split_f32_packets_and_sanitizes_non_finite_and_out_of_range_samples() {
        let mut stream = InputStream::new(None);
        let raw: Vec<u8> = [0.5f32, -0.25, f32::NAN, f32::INFINITY, -2.5, 3.0].iter().flat_map(|v| v.to_le_bytes()).collect();
        assert_eq!(stream.push_bytes(&raw[..3]), 0);
        assert_eq!(stream.push_bytes(&raw[3..11]), 1);
        assert_eq!(stream.push_bytes(&raw[11..]), 2);
        let decoded: Vec<f32> = stream.samples.into_iter().collect();
        assert_eq!(decoded, vec![0.5, -0.25, 0.0, 0.0, -1.0, 1.0]);
    }

    #[test]
    fn mixes_multiple_own_streams_clamps_and_does_not_stall_on_empty_sibling() {
        let mut state = State::default();
        let mut first = InputStream::new(None);
        let mut second = InputStream::new(None);
        let empty = InputStream::new(None);
        first.push_frame([0.75, -0.75]);
        first.push_frame([0.25, 0.25]);
        second.push_frame([0.5, -0.5]);
        state.streams.insert(1, first);
        state.streams.insert(2, second);
        state.streams.insert(3, empty);
        let mut out = [9.0f32; 4];
        assert_eq!(state.drain_mixed(&mut out), 2);
        assert_eq!(out, [1.0, -1.0, 0.25, 0.25]);
        assert!(!state.has_samples());
    }

    #[test]
    fn per_stream_queue_caps_at_one_second() {
        let mut stream = InputStream::new(None);
        for index in 0..(RATE as usize + 500) {
            let value = (index as f32) / 100_000.0;
            stream.push_frame([value, -value]);
        }
        assert_eq!(stream.samples.len(), MAX_QUEUED_FLOATS);
        assert_eq!(stream.samples[0], 500.0 / 100_000.0);
    }

    #[test]
    fn record_stream_stays_in_order_and_ends_on_kill_move_or_oversized_packet() {
        let moved = protocol::RecordStreamMovedParams {
            stream_index: 5,
            device_index: 1,
            device_name: c"microphone".into(),
            device_suspended: false,
            buffer_attr: Default::default(),
            configured_source_latency: 0,
        };
        for terminator in [Command::RecordStreamKilled(5), Command::RecordStreamMoved(moved)] {
            let sound = CallSound { pid: 1, state: Mutex::default(), ready: Condvar::new() };
            lock(&sound.state).streams.insert(7, InputStream::new(None));
            let messages = [
                f32_packet(5, &[0.25, -0.25]),
                notice(Command::Started(5)),
                f32_packet(9, &[0.9, 0.9]),
                f32_packet(5, &[0.5, -0.5]),
                notice(terminator),
                f32_packet(5, &[0.75, 0.75]),
            ];
            let bytes = messages.concat();
            let mut input = bytes.as_slice();
            sound.follow_stream(7, &mut input, protocol::MAX_VERSION, 5).unwrap();
            assert_eq!(input.len(), messages[5].len());
            let mut out = [0.0f32; 8];
            assert_eq!(sound.read(&mut out, Duration::ZERO), 2);
            assert_eq!(&out[..4], &[0.25, -0.25, 0.5, -0.5]);
        }

        let sound = CallSound { pid: 1, state: Mutex::default(), ready: Condvar::new() };
        lock(&sound.state).streams.insert(7, InputStream::new(None));
        let mut oversized = f32_packet(5, &[]);
        oversized[..4].copy_from_slice(&(LARGEST + 1).to_be_bytes());
        sound.follow_stream(7, &mut oversized.as_slice(), protocol::MAX_VERSION, 5).unwrap();
        assert!(!lock(&sound.state).has_samples());
    }

    #[test]
    fn drains_last_sound_before_loss_and_paces_silence_when_idle() {
        let sound = Arc::new(CallSound { pid: 1, state: Mutex::default(), ready: Condvar::new() });
        {
            let mut state = lock(&sound.state);
            let mut stream = InputStream::new(None);
            stream.push_frame([0.125, -0.125]);
            stream.push_frame([0.25, -0.25]);
            state.streams.insert(1, stream);
            state.lost = true;
        }
        let mut out = [9.0f32; 2];
        assert_eq!(sound.read(&mut out, Duration::from_millis(50)), 1);
        assert_eq!(out, [0.125, -0.125]);
        assert_eq!(sound.read(&mut out, Duration::from_millis(50)), 1);
        assert_eq!(out, [0.25, -0.25]);
        assert_eq!(sound.read(&mut out, Duration::from_millis(50)), -1);

        let idle = Arc::new(CallSound { pid: 1, state: Mutex::default(), ready: Condvar::new() });
        let mut silence = [1.0f32; PACE_FRAMES * CHANNELS];
        assert_eq!(idle.read(&mut silence, Duration::ZERO), 0);
        assert_eq!(idle.read(&mut silence, Duration::from_millis(40)), PACE_FRAMES as isize);
        assert!(silence.iter().all(|&sample| sample == 0.0));
        let mut tiny = [0.0f32; 1];
        assert_eq!(idle.read(&mut tiny, Duration::from_millis(10)), -1);
    }

    #[test]
    fn close_wakes_blocked_read_immediately() {
        let sound = Arc::new(CallSound { pid: 1, state: Mutex::default(), ready: Condvar::new() });
        lock(&OPEN).insert(777, sound);
        let started = Instant::now();
        let handle = thread::spawn(move || {
            let mut out = [0.0f32; 64];
            client_call_sound_read(777, (&mut out[..]).into(), 2_000)
        });
        thread::sleep(Duration::from_millis(5));
        client_call_sound_close(777);
        assert_eq!(handle.join().unwrap(), -1);
        assert!(started.elapsed() < Duration::from_millis(500));
        let mut out = [0.0f32; 8];
        assert_eq!(client_call_sound_read(777, (&mut out[..]).into(), 10), -1);
    }

    #[test]
    fn subscription_filter_reacts_only_to_sink_input_events() {
        let event = |facility| SubscriptionEvent { event_facility: facility, event_type: protocol::SubscriptionEventType::New, index: Some(1) };
        assert!(matters(&event(SubscriptionEventFacility::SinkInput)));
        assert!(!matters(&event(SubscriptionEventFacility::Sink)));
        assert!(!matters(&event(SubscriptionEventFacility::Source)));
        assert!(!matters(&event(SubscriptionEventFacility::Server)));
    }

    #[test]
    fn record_stream_request_binds_directly_to_sink_input_with_no_move() {
        let params = record_stream_params(42);
        assert_eq!(params.direct_on_input_index, Some(42));
        assert_eq!(params.source_index, None);
        assert_eq!(params.source_name, None);
        assert!(params.flags.no_move);
        assert!(params.flags.adjust_latency);
        assert_eq!(params.sample_spec, protocol::SampleSpec { format: protocol::SampleFormat::Float32Le, channels: 2, sample_rate: 48_000 });
        assert_eq!(params.channel_map, protocol::ChannelMap::stereo());

        let (mut client_end, mut server_end) = UnixStream::pair().unwrap();
        let command = Command::CreateRecordStream(params.clone());
        protocol::write_command_message(&mut client_end, 1, &command, protocol::MAX_VERSION).unwrap();
        let mut reader = BufReader::new(&mut server_end);
        let (_, received) = protocol::read_command_message(&mut reader, protocol::MAX_VERSION).unwrap();
        assert_eq!(received, Command::CreateRecordStream(params));
    }
}
