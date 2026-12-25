use crate::{
    linux_microphone::{ANSWER, Server, addresses, connect, is_denied},
    linux_output::is_served,
    sound::lock,
};
use pulseaudio::protocol::{
    self, ClientInfo, Command, CommandTag, Prop, ProtocolError, SinkInputInfo, SubscriptionEvent, SubscriptionEventFacility, SubscriptionMask, TagStructRead, TagStructReader,
};
use safer_ffi::{prelude::*, slice};
use std::{
    collections::{BTreeMap, BTreeSet, VecDeque},
    env,
    ffi::CStr,
    io::{BufRead, BufReader, Read},
    net::Shutdown,
    os::unix::net::UnixStream,
    path::Path,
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

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
struct SandboxState {
    sandboxed: bool,
    nested_pid_ns: bool,
}

enum ProcessIdentity<'a> {
    SecPid(&'a [u8]),
    Flatpak { instance_id: &'a [u8], pid: Vec<u8>, pulse_sec_pid: Option<&'a [u8]> },
    Snap { snap_id: &'a [u8], pid: Vec<u8>, pulse_sec_pid: Option<&'a [u8]> },
    HostPid { pid: Vec<u8>, pulse_sec_pid: Option<&'a [u8]>, is_pipewire_pulse: bool },
    Refuse,
}

struct CallSound {
    pid: u32,
    sandbox: SandboxState,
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

fn prop_bytes<'a>(props: &'a protocol::Props, key: &CStr) -> Option<&'a [u8]> {
    props.get_bytes(key).map(|raw| raw.strip_suffix(b"\0").unwrap_or(raw)).filter(|raw| !raw.is_empty())
}

fn is_pipewire_pulse_client(props: &protocol::Props) -> bool {
    prop_bytes(props, c"client.api") == Some(b"pipewire-pulse")
}

fn flatpak_instance_id(props: &protocol::Props) -> Option<&[u8]> {
    prop_bytes(props, c"pipewire.access.portal.instance_id").or_else(|| prop_bytes(props, c"pipewire.sec.instance-id"))
}

fn has_sandbox_props(props: &protocol::Props) -> bool {
    prop_bytes(props, c"pipewire.access") == Some(b"flatpak")
        || prop_bytes(props, c"pipewire.sec.flatpak").is_some()
        || prop_bytes(props, c"pipewire.access.portal.app_id").is_some()
        || flatpak_instance_id(props).is_some()
        || prop_bytes(props, c"pipewire.snap.id").is_some()
}

fn has_nested_pid_namespace(proc_status: &str) -> bool {
    proc_status.lines().any(|line| line.strip_prefix("NSpid:").is_some_and(|rest| rest.split_whitespace().count() > 1))
}

fn detect_sandbox(flatpak_info_exists: bool, variable: impl Fn(&str) -> Option<String>, proc_status: Option<&str>) -> SandboxState {
    let non_empty = |name: &str| variable(name).is_some_and(|value| !value.is_empty());
    let nested_pid_ns = proc_status.is_some_and(has_nested_pid_namespace);
    let sandboxed = flatpak_info_exists || non_empty("FLATPAK_ID") || non_empty("SNAP") || non_empty("SNAP_NAME") || nested_pid_ns;
    SandboxState { sandboxed, nested_pid_ns }
}

fn sandbox_state() -> SandboxState {
    let proc_status = std::fs::read_to_string("/proc/self/status").ok();
    detect_sandbox(Path::new("/.flatpak-info").exists(), |name| env::var(name).ok(), proc_status.as_deref())
}

impl<'a> ProcessIdentity<'a> {
    fn detect(self_client: Option<&'a ClientInfo>, pid: u32, sandbox: SandboxState) -> Self {
        let pid_bytes = pid.to_string().into_bytes();
        if let Some(me) = self_client {
            let is_pw_pulse = is_pipewire_pulse_client(&me.props);
            let sec_pid = prop_bytes(&me.props, c"pipewire.sec.pid");
            // On pipewire-pulse, pipewire.sec.pid is the pipewire-pulse daemon PID shared by every PulseAudio client;
            // only treat pipewire.sec.pid as per-process when the client is not mediated by pipewire-pulse.
            if !is_pw_pulse
                && let Some(sec_pid) = sec_pid
            {
                return Self::SecPid(sec_pid);
            }
            if let Some(instance_id) = flatpak_instance_id(&me.props) {
                return Self::Flatpak { instance_id, pid: pid_bytes, pulse_sec_pid: sec_pid };
            }
            if !sandbox.nested_pid_ns
                && let Some(snap_id) = prop_bytes(&me.props, c"pipewire.snap.id")
            {
                return Self::Snap { snap_id, pid: pid_bytes, pulse_sec_pid: sec_pid };
            }
            if sandbox.sandboxed || has_sandbox_props(&me.props) {
                return Self::Refuse;
            }
            return Self::HostPid { pid: pid_bytes, pulse_sec_pid: if is_pw_pulse { sec_pid } else { None }, is_pipewire_pulse: is_pw_pulse };
        }
        if sandbox.sandboxed { Self::Refuse } else { Self::HostPid { pid: pid_bytes, pulse_sec_pid: None, is_pipewire_pulse: false } }
    }

    fn matches_input(&self, input: &SinkInputInfo, clients_by_id: &BTreeMap<u32, &ClientInfo>) -> bool {
        match self {
            Self::Refuse => false,
            Self::SecPid(my_sec_pid) => input
                .client_index
                .and_then(|idx| clients_by_id.get(&idx))
                .is_some_and(|client| !is_pipewire_pulse_client(&client.props) && prop_bytes(&client.props, c"pipewire.sec.pid") == Some(*my_sec_pid)),
            Self::Flatpak { instance_id, pid, pulse_sec_pid } => input.client_index.and_then(|idx| clients_by_id.get(&idx)).is_some_and(|client| {
                if flatpak_instance_id(&client.props) != Some(*instance_id) {
                    return false;
                }
                if is_pipewire_pulse_client(&client.props)
                    && let Some(my_pulse_sec_pid) = pulse_sec_pid
                    && prop_bytes(&client.props, c"pipewire.sec.pid") != Some(*my_pulse_sec_pid)
                {
                    return false;
                }
                prop_bytes(&client.props, c"application.process.id") == Some(pid.as_slice())
            }),
            Self::Snap { snap_id, pid, pulse_sec_pid } => input.client_index.and_then(|idx| clients_by_id.get(&idx)).is_some_and(|client| {
                if prop_bytes(&client.props, c"pipewire.snap.id") != Some(*snap_id) {
                    return false;
                }
                if !is_pipewire_pulse_client(&client.props)
                    && let Some(client_sec_pid) = prop_bytes(&client.props, c"pipewire.sec.pid")
                {
                    return client_sec_pid == pid.as_slice();
                }
                if is_pipewire_pulse_client(&client.props)
                    && let Some(my_pulse_sec_pid) = pulse_sec_pid
                    && prop_bytes(&client.props, c"pipewire.sec.pid") != Some(*my_pulse_sec_pid)
                {
                    return false;
                }
                prop_bytes(&client.props, c"application.process.id") == Some(pid.as_slice())
            }),
            Self::HostPid { pid, pulse_sec_pid, is_pipewire_pulse } => {
                let Some(client_idx) = input.client_index else {
                    return !is_pipewire_pulse
                        && !has_sandbox_props(&input.props)
                        && prop_bytes(&input.props, c"pipewire.sec.pid").is_none()
                        && prop_bytes(&input.props, c"application.process.id") == Some(pid.as_slice());
                };
                let Some(client) = clients_by_id.get(&client_idx) else {
                    return false;
                };
                if has_sandbox_props(&client.props) {
                    return false;
                }
                if !is_pipewire_pulse_client(&client.props)
                    && let Some(client_sec_pid) = prop_bytes(&client.props, c"pipewire.sec.pid")
                {
                    return client_sec_pid == pid.as_slice();
                }
                if is_pipewire_pulse_client(&client.props)
                    && let Some(my_pulse_sec_pid) = pulse_sec_pid
                    && prop_bytes(&client.props, c"pipewire.sec.pid") != Some(*my_pulse_sec_pid)
                {
                    return false;
                }
                if let Some(client_pid) = prop_bytes(&client.props, c"application.process.id") {
                    return client_pid == pid.as_slice();
                }
                !is_pipewire_pulse && prop_bytes(&input.props, c"application.process.id") == Some(pid.as_slice())
            }
        }
    }
}

fn select_own_sink_inputs_with_identity(inputs: &[SinkInputInfo], clients: &[ClientInfo], identity: &ProcessIdentity<'_>) -> BTreeSet<u32> {
    if matches!(identity, ProcessIdentity::Refuse) {
        return BTreeSet::new();
    }
    let clients_by_id: BTreeMap<u32, &ClientInfo> = clients.iter().map(|client| (client.index, client)).collect();
    inputs.iter().filter(|input| identity.matches_input(input, &clients_by_id)).map(|input| input.index).collect()
}

fn select_own_sink_inputs(inputs: &[SinkInputInfo], clients: &[ClientInfo], self_client_id: u32, pid: u32, sandbox: SandboxState) -> BTreeSet<u32> {
    let self_client = clients.iter().find(|client| client.index == self_client_id);
    let identity = ProcessIdentity::detect(self_client, pid, sandbox);
    select_own_sink_inputs_with_identity(inputs, clients, &identity)
}

fn matters(event: &SubscriptionEvent) -> bool {
    event.event_facility == SubscriptionEventFacility::SinkInput
}

fn connect_server() -> Result<(Server, u32), ProtocolError> {
    let connection = connect(&addresses(|name| env::var(name).ok()))?;
    connection.set_read_timeout(Some(ANSWER))?;
    let mut server = Server { connection: BufReader::new(connection), version: protocol::MAX_VERSION };
    let client_id = server.login()?;
    Ok((server, client_id))
}

fn ask_subscribed<T>(
    server: &mut Server,
    seq: u32,
    command: &Command,
    decode: impl FnOnce(&mut TagStructReader<'_>, u16) -> Result<T, ProtocolError>,
) -> Result<(T, bool), ProtocolError> {
    protocol::write_command_message(server.connection.get_mut(), seq, command, server.version)?;
    let mut saw_event = false;
    let mut message = Vec::new();
    loop {
        let header = protocol::read_descriptor(&mut server.connection)?;
        if header.length > LARGEST {
            return Err(ProtocolError::Invalid("oversized server packet".into()));
        }
        message.resize(header.length as usize, 0);
        server.connection.read_exact(&mut message)?;
        if header.channel != u32::MAX {
            continue;
        }
        let mut cursor = message.as_slice();
        let mut reader = TagStructReader::new(&mut cursor, server.version);
        let tag: CommandTag = reader.read_enum()?;
        let reply_seq = reader.read_u32()?;
        match tag {
            CommandTag::Error if reply_seq == seq => return Err(ProtocolError::ServerError(reader.read_enum()?)),
            CommandTag::Reply if reply_seq == seq => return Ok((decode(&mut reader, server.version)?, saw_event)),
            CommandTag::SubscribeEvent => {
                if let Ok(event) = reader.read::<SubscriptionEvent>()
                    && matters(&event)
                {
                    saw_event = true;
                }
            }
            _ => continue,
        }
    }
}

fn subscribe_and_list(server: &mut Server, self_client_id: u32, pid: u32, sandbox: SandboxState) -> Result<(BTreeSet<u32>, bool), ProtocolError> {
    ask_subscribed(server, 1, &Command::Subscribe(SubscriptionMask::SINK_INPUT), |_, _| Ok(()))?;
    let (clients, _) = ask_subscribed(server, 2, &Command::GetClientInfoList, <Vec<ClientInfo> as TagStructRead>::read)?;
    let (inputs, saw_event) = ask_subscribed(server, 3, &Command::GetSinkInputInfoList, <Vec<SinkInputInfo> as TagStructRead>::read)?;
    let self_client = clients.iter().find(|client| client.index == self_client_id);
    let identity = ProcessIdentity::detect(self_client, pid, sandbox);
    if matches!(identity, ProcessIdentity::Refuse) {
        return Err(ProtocolError::Invalid("sandboxed without server-attested client identity".into()));
    }
    Ok((select_own_sink_inputs_with_identity(&inputs, &clients, &identity), saw_event))
}

fn query_own_sink_inputs(pid: u32, sandbox: SandboxState) -> Result<BTreeSet<u32>, ProtocolError> {
    let (mut server, self_client_id) = connect_server()?;
    let clients: Vec<ClientInfo> = server.ask(&Command::GetClientInfoList)?;
    let inputs: Vec<SinkInputInfo> = server.ask(&Command::GetSinkInputInfoList)?;
    Ok(select_own_sink_inputs(&inputs, &clients, self_client_id, pid, sandbox))
}

fn record_stream_params(sink_input_index: u32) -> protocol::RecordStreamParams {
    let mut props = protocol::Props::new();
    props.set(Prop::MediaName, c"Telegram Call Sound");
    props.set_bytes(c"node.dont-fallback", c"true".to_bytes_with_nul());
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

fn is_monitor_record_reply(reply: &protocol::CreateRecordStreamReply) -> bool {
    reply.sink_name.as_deref().is_some_and(|name| name.to_bytes().ends_with(b".monitor"))
}

fn open_sink_input_record_on(server: &mut Server, sink_input_index: u32) -> Result<u32, ProtocolError> {
    let reply: protocol::CreateRecordStreamReply = server.ask(&Command::CreateRecordStream(record_stream_params(sink_input_index)))?;
    if !is_monitor_record_reply(&reply) {
        return Err(ProtocolError::Invalid("record stream did not attach to a sink monitor".into()));
    }
    Ok(reply.channel)
}

fn open_sink_input_record(sink_input_index: u32) -> Result<(Server, u32), ProtocolError> {
    let (mut server, _) = connect_server()?;
    let channel = open_sink_input_record_on(&mut server, sink_input_index)?;
    server.connection.get_ref().set_read_timeout(None)?;
    Ok((server, channel))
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

    fn watch(self: Arc<Self>, mut server: Server, needs_refresh: bool) {
        if needs_refresh
            && let Ok(wanted) = query_own_sink_inputs(self.pid, self.sandbox)
        {
            self.sync_streams(&wanted);
        }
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
            if let Ok(wanted) = query_own_sink_inputs(self.pid, self.sandbox) {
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
    let (mut server, self_client_id) = connect_server()?;
    let pid = std::process::id();
    let sandbox = sandbox_state();
    let (initial, needs_refresh) = subscribe_and_list(&mut server, self_client_id, pid, sandbox)?;
    server.connection.get_ref().set_read_timeout(None)?;
    let watcher = server.connection.get_ref().try_clone()?;
    let sound = Arc::new(CallSound { pid, sandbox, state: Mutex::new(State { watcher: Some(watcher), ..Default::default() }), ready: Condvar::new() });
    if let Some(previous) = lock(&OPEN).insert(id, sound.clone()) {
        previous.close();
    }
    sound.sync_streams(&initial);
    let watch_sound = sound.clone();
    if let Err(error) = thread::Builder::new().name("call-sound".into()).spawn(move || watch_sound.watch(server, needs_refresh)) {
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

    const HOST: SandboxState = SandboxState { sandboxed: false, nested_pid_ns: false };
    const SANDBOX: SandboxState = SandboxState { sandboxed: true, nested_pid_ns: false };
    const NESTED_SANDBOX: SandboxState = SandboxState { sandboxed: true, nested_pid_ns: true };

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
    fn only_sink_inputs_of_this_process_are_selected_on_plain_pulseaudio_host() {
        let clients = [
            client(9, &[(c"application.process.id", b"4242\0")]),
            client(10, &[(c"application.process.id", b"4242\0")]),
            client(11, &[(c"application.process.id", b"9999\0")]),
            client(12, &[]),
        ];
        let inputs = [
            sink_input(1, Some(10), &[]),
            sink_input(2, Some(11), &[]),
            // Owning client declares a different PID, so spoofed sink_input props must be rejected.
            sink_input(7, Some(11), &[(c"application.process.id", b"4242\0")]),
            sink_input(3, Some(12), &[(c"application.process.id", b"4242\0")]),
            sink_input(4, None, &[(c"application.process.id", b"4242")]),
            sink_input(5, Some(12), &[(c"application.process.id", b"42420\0")]),
            sink_input(6, None, &[]),
        ];
        assert_eq!(select_own_sink_inputs(&inputs, &clients, 9, 4242, HOST), BTreeSet::from([1, 3, 4]));
        assert_eq!(select_own_sink_inputs(&inputs, &clients, 9, 7777, HOST), BTreeSet::new());
    }

    #[test]
    fn direct_pipewire_sec_pid_matches_across_pid_namespace_and_rejects_spoofing() {
        let clients = [
            client(100, &[(c"pipewire.sec.pid", b"54321\0"), (c"application.process.id", b"2\0")]),
            client(101, &[(c"pipewire.sec.pid", b"54321\0"), (c"application.process.id", b"2\0")]),
            // Spoofing app claims our namespace PID and even our host PID in application.process.id,
            // but its server-attested pipewire.sec.pid differs or is missing.
            client(102, &[(c"pipewire.sec.pid", b"99999\0"), (c"application.process.id", b"2\0")]),
            client(103, &[(c"pipewire.sec.pid", b"99999\0"), (c"application.process.id", b"54321\0")]),
            client(104, &[(c"application.process.id", b"2\0")]),
        ];
        let inputs = [
            sink_input(1, Some(101), &[]),
            sink_input(2, Some(102), &[(c"pipewire.sec.pid", b"54321\0"), (c"application.process.id", b"2\0")]),
            sink_input(3, Some(103), &[]),
            sink_input(4, Some(104), &[(c"application.process.id", b"2\0")]),
            sink_input(5, None, &[(c"pipewire.sec.pid", b"54321\0"), (c"application.process.id", b"2\0")]),
        ];
        // Local PID is 2 (nested PID namespace), server-attested host PID is 54321.
        assert_eq!(select_own_sink_inputs(&inputs, &clients, 100, 2, NESTED_SANDBOX), BTreeSet::from([1]));
    }

    #[test]
    fn pipewire_pulse_shared_daemon_sec_pid_never_captures_other_apps_on_host() {
        // Real pipewire-pulse sets client.api="pipewire-pulse" and pipewire.sec.pid=<pipewire-pulse daemon PID>
        // on EVERY PulseAudio client. Matching on pipewire.sec.pid alone would capture every app on the desktop!
        let clients = [
            client(200, &[(c"client.api", b"pipewire-pulse\0"), (c"pipewire.sec.pid", b"1561\0"), (c"application.process.id", b"4242\0")]),
            // Own playback via pipewire-pulse.
            client(201, &[(c"client.api", b"pipewire-pulse\0"), (c"pipewire.sec.pid", b"1561\0"), (c"application.process.id", b"4242\0")]),
            // Own playback via native PipeWire / pipewire-alsa (direct SO_PEERCRED = our real host PID).
            client(202, &[(c"client.api", b"pipewire-alsa\0"), (c"pipewire.sec.pid", b"4242\0"), (c"application.process.id", b"4242\0")]),
            // Spotify via pipewire-pulse shares daemon pipewire.sec.pid=1561, different PID.
            client(203, &[(c"client.api", b"pipewire-pulse\0"), (c"pipewire.sec.pid", b"1561\0"), (c"application.process.id", b"8888\0")]),
            // Malicious native PipeWire client spoofs application.process.id=4242, but pipewire.sec.pid=9999.
            client(204, &[(c"client.api", b"pipewire-alsa\0"), (c"pipewire.sec.pid", b"9999\0"), (c"application.process.id", b"4242\0")]),
            // Flatpak app whose sandbox PID happens to equal 4242 must be rejected by an unsandboxed host process.
            client(
                205,
                &[
                    (c"client.api", b"pipewire-pulse\0"),
                    (c"pipewire.sec.pid", b"1561\0"),
                    (c"pipewire.access", b"flatpak\0"),
                    (c"pipewire.access.portal.instance_id", b"1111\0"),
                    (c"application.process.id", b"4242\0"),
                ],
            ),
        ];
        let inputs = [
            sink_input(1, Some(201), &[]),
            sink_input(2, Some(202), &[]),
            sink_input(3, Some(203), &[(c"application.process.id", b"4242\0")]),
            sink_input(4, Some(204), &[]),
            sink_input(5, Some(205), &[]),
            sink_input(6, None, &[(c"application.process.id", b"4242\0")]),
        ];
        assert_eq!(select_own_sink_inputs(&inputs, &clients, 200, 4242, HOST), BTreeSet::from([1, 2]));
    }

    #[test]
    fn flatpak_on_pipewire_pulse_isolates_by_attested_instance_id_and_pid() {
        let clients = [
            client(
                300,
                &[
                    (c"client.api", b"pipewire-pulse\0"),
                    (c"pipewire.sec.pid", b"1561\0"),
                    (c"pipewire.access", b"flatpak\0"),
                    (c"pipewire.access.portal.instance_id", b"3918273645\0"),
                    (c"application.process.id", b"2\0"),
                ],
            ),
            // Own playback via pipewire-pulse inside the same Flatpak instance.
            client(
                301,
                &[
                    (c"client.api", b"pipewire-pulse\0"),
                    (c"pipewire.sec.pid", b"1561\0"),
                    (c"pipewire.access", b"flatpak\0"),
                    (c"pipewire.access.portal.instance_id", b"3918273645\0"),
                    (c"application.process.id", b"2\0"),
                ],
            ),
            // Own playback via native pipewire-alsa inside the same Flatpak instance.
            client(
                302,
                &[
                    (c"client.api", b"pipewire-alsa\0"),
                    (c"pipewire.sec.pid", b"54321\0"),
                    (c"pipewire.access.portal.instance_id", b"3918273645\0"),
                    (c"application.process.id", b"2\0"),
                ],
            ),
            // Another Flatpak app that also has PID 2 inside its own PID namespace!
            client(
                303,
                &[
                    (c"client.api", b"pipewire-pulse\0"),
                    (c"pipewire.sec.pid", b"1561\0"),
                    (c"pipewire.access", b"flatpak\0"),
                    (c"pipewire.access.portal.instance_id", b"9999999999\0"),
                    (c"application.process.id", b"2\0"),
                ],
            ),
            // Host app claiming PID 2 without a Flatpak instance_id.
            client(304, &[(c"client.api", b"pipewire-pulse\0"), (c"pipewire.sec.pid", b"1561\0"), (c"application.process.id", b"2\0")]),
            // Helper process inside our own Flatpak instance with a different PID.
            client(
                305,
                &[
                    (c"client.api", b"pipewire-pulse\0"),
                    (c"pipewire.sec.pid", b"1561\0"),
                    (c"pipewire.access.portal.instance_id", b"3918273645\0"),
                    (c"application.process.id", b"7\0"),
                ],
            ),
        ];
        let inputs = [
            sink_input(1, Some(301), &[]),
            sink_input(2, Some(302), &[]),
            sink_input(3, Some(303), &[]),
            sink_input(4, Some(304), &[]),
            sink_input(5, Some(305), &[]),
        ];
        assert_eq!(select_own_sink_inputs(&inputs, &clients, 300, 2, NESTED_SANDBOX), BTreeSet::from([1, 2]));
    }

    #[test]
    fn snap_on_pipewire_pulse_isolates_by_snap_id_and_refuses_in_nested_pid_ns() {
        let clients = [
            client(
                400,
                &[
                    (c"client.api", b"pipewire-pulse\0"),
                    (c"pipewire.sec.pid", b"1561\0"),
                    (c"pipewire.snap.id", b"telegram-desktop\0"),
                    (c"application.process.id", b"4242\0"),
                ],
            ),
            client(
                401,
                &[
                    (c"client.api", b"pipewire-pulse\0"),
                    (c"pipewire.sec.pid", b"1561\0"),
                    (c"pipewire.snap.id", b"telegram-desktop\0"),
                    (c"application.process.id", b"4242\0"),
                ],
            ),
            client(
                402,
                &[
                    (c"client.api", b"pipewire-pulse\0"),
                    (c"pipewire.sec.pid", b"1561\0"),
                    (c"pipewire.snap.id", b"spotify\0"),
                    (c"application.process.id", b"4242\0"),
                ],
            ),
            client(403, &[(c"client.api", b"pipewire-pulse\0"), (c"pipewire.sec.pid", b"1561\0"), (c"application.process.id", b"4242\0")]),
        ];
        let inputs = [sink_input(1, Some(401), &[]), sink_input(2, Some(402), &[]), sink_input(3, Some(403), &[])];
        assert_eq!(select_own_sink_inputs(&inputs, &clients, 400, 4242, SANDBOX), BTreeSet::from([1]));
        assert_eq!(select_own_sink_inputs(&inputs, &clients, 400, 4242, NESTED_SANDBOX), BTreeSet::new());
    }

    #[test]
    fn sandboxed_process_refuses_capture_without_server_attested_identity() {
        // Plain PulseAudio (no PipeWire identity properties).
        let plain_clients = [
            client(10, &[(c"application.process.id", b"2\0")]),
            client(11, &[(c"application.process.id", b"2\0")]),
        ];
        let plain_inputs = [sink_input(1, Some(11), &[(c"application.process.id", b"2\0")]), sink_input(2, None, &[(c"application.process.id", b"2\0")])];
        assert_eq!(select_own_sink_inputs(&plain_inputs, &plain_clients, 10, 2, SANDBOX), BTreeSet::new());
        assert_eq!(select_own_sink_inputs(&plain_inputs, &plain_clients, 10, 2, NESTED_SANDBOX), BTreeSet::new());

        // PipeWire-pulse without Flatpak instance_id or Snap ID (only shared daemon pipewire.sec.pid).
        let pw_pulse_clients = [
            client(20, &[(c"client.api", b"pipewire-pulse\0"), (c"pipewire.sec.pid", b"1561\0"), (c"application.process.id", b"2\0")]),
            client(21, &[(c"client.api", b"pipewire-pulse\0"), (c"pipewire.sec.pid", b"1561\0"), (c"application.process.id", b"2\0")]),
        ];
        let pw_pulse_inputs = [sink_input(1, Some(21), &[])];
        assert_eq!(select_own_sink_inputs(&pw_pulse_inputs, &pw_pulse_clients, 20, 2, SANDBOX), BTreeSet::new());
        assert_eq!(select_own_sink_inputs(&pw_pulse_inputs, &pw_pulse_clients, 20, 2, NESTED_SANDBOX), BTreeSet::new());
    }

    #[test]
    fn detects_sandbox_from_flatpak_snap_and_nested_nspid() {
        assert!(!has_nested_pid_namespace("Name:\tTelegram\nPid:\t1234\nNSpid:\t1234\n"));
        assert!(has_nested_pid_namespace("Name:\tTelegram\nPid:\t1234\nNSpid:\t1234\t2\n"));
        assert!(has_nested_pid_namespace("NSpid:\t1000\t200\t2\n"));
        assert!(!has_nested_pid_namespace("Name:\tTelegram\nPid:\t1234\n"));

        let no_env = |_: &str| None;
        assert_eq!(detect_sandbox(false, no_env, Some("NSpid:\t1234\n")), HOST);
        assert_eq!(detect_sandbox(true, no_env, Some("NSpid:\t2\n")), SANDBOX);
        assert_eq!(detect_sandbox(false, |k| (k == "SNAP").then(|| "/snap/telegram".into()), None), SANDBOX);
        assert_eq!(detect_sandbox(false, |k| (k == "SNAP_NAME").then(|| "telegram-desktop".into()), None), SANDBOX);
        assert_eq!(detect_sandbox(false, |k| (k == "SNAP").then(|| String::new()), None), HOST);
        assert_eq!(detect_sandbox(false, no_env, Some("NSpid:\t1234\t2\n")), NESTED_SANDBOX);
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
            let sound = CallSound { pid: 1, sandbox: HOST, state: Mutex::default(), ready: Condvar::new() };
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

        let sound = CallSound { pid: 1, sandbox: HOST, state: Mutex::default(), ready: Condvar::new() };
        lock(&sound.state).streams.insert(7, InputStream::new(None));
        let mut oversized = f32_packet(5, &[]);
        oversized[..4].copy_from_slice(&(LARGEST + 1).to_be_bytes());
        sound.follow_stream(7, &mut oversized.as_slice(), protocol::MAX_VERSION, 5).unwrap();
        assert!(!lock(&sound.state).has_samples());
    }

    #[test]
    fn drains_last_sound_before_loss_and_paces_silence_when_idle() {
        let sound = Arc::new(CallSound { pid: 1, sandbox: HOST, state: Mutex::default(), ready: Condvar::new() });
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

        let idle = Arc::new(CallSound { pid: 1, sandbox: HOST, state: Mutex::default(), ready: Condvar::new() });
        let mut silence = [1.0f32; PACE_FRAMES * CHANNELS];
        assert_eq!(idle.read(&mut silence, Duration::ZERO), 0);
        assert_eq!(idle.read(&mut silence, Duration::from_millis(40)), PACE_FRAMES as isize);
        assert!(silence.iter().all(|&sample| sample == 0.0));
        let mut tiny = [0.0f32; 1];
        assert_eq!(idle.read(&mut tiny, Duration::from_millis(10)), -1);
    }

    #[test]
    fn close_wakes_blocked_read_immediately() {
        let sound = Arc::new(CallSound { pid: 1, sandbox: HOST, state: Mutex::default(), ready: Condvar::new() });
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
    fn record_stream_request_sets_dont_fallback_direct_on_input_and_no_move() {
        let params = record_stream_params(42);
        assert_eq!(params.direct_on_input_index, Some(42));
        assert_eq!(params.source_index, None);
        assert_eq!(params.source_name, None);
        assert!(params.flags.no_move);
        assert!(params.flags.adjust_latency);
        assert_eq!(params.props.get_bytes(c"node.dont-fallback"), Some(b"true\0".as_slice()));
        assert_eq!(params.sample_spec, protocol::SampleSpec { format: protocol::SampleFormat::Float32Le, channels: 2, sample_rate: 48_000 });
        assert_eq!(params.channel_map, protocol::ChannelMap::stereo());

        let (mut client_end, mut server_end) = UnixStream::pair().unwrap();
        let command = Command::CreateRecordStream(params.clone());
        protocol::write_command_message(&mut client_end, 1, &command, protocol::MAX_VERSION).unwrap();
        let mut reader = BufReader::new(&mut server_end);
        let (_, received) = protocol::read_command_message(&mut reader, protocol::MAX_VERSION).unwrap();
        assert_eq!(received, Command::CreateRecordStream(params));
        if let Command::CreateRecordStream(decoded) = received {
            assert_eq!(decoded.props.get_bytes(c"node.dont-fallback"), Some(b"true\0".as_slice()));
            assert_eq!(decoded.direct_on_input_index, Some(42));
            assert!(decoded.flags.no_move);
        } else {
            unreachable!();
        }
    }

    #[test]
    fn open_record_stream_rejects_microphone_fallback_reply_and_accepts_monitor() {
        for (source_name, expected_ok) in [(Some(c"alsa_output.pci.analog-stereo.monitor"), true), (Some(c"alsa_input.pci.analog-stereo"), false), (None, false)] {
            let (client_end, server_end) = UnixStream::pair().unwrap();
            let mock = thread::spawn(move || {
                let mut reader = BufReader::new(server_end);
                let (seq, cmd) = protocol::read_command_message(&mut reader, protocol::MAX_VERSION).unwrap();
                match cmd {
                    Command::CreateRecordStream(params) => {
                        assert_eq!(params.direct_on_input_index, Some(42));
                        assert_eq!(params.props.get_bytes(c"node.dont-fallback"), Some(b"true\0".as_slice()));
                    }
                    other => panic!("unexpected command: {other:?}"),
                }
                let reply = protocol::CreateRecordStreamReply {
                    channel: 7,
                    stream_index: 99,
                    sink_index: 3,
                    sink_name: source_name.map(Into::into),
                    ..Default::default()
                };
                protocol::write_reply_message(reader.get_mut(), seq, &reply, protocol::MAX_VERSION).unwrap();
            });
            let mut server = Server { connection: BufReader::new(client_end), version: protocol::MAX_VERSION };
            let result = open_sink_input_record_on(&mut server, 42);
            mock.join().unwrap();
            if expected_ok {
                assert_eq!(result.unwrap(), 7);
            } else {
                assert!(result.is_err());
            }
        }
    }

    #[test]
    fn startup_subscribes_before_listing_and_handles_interleaved_events() {
        let (client_end, server_end) = UnixStream::pair().unwrap();
        let mock = thread::spawn(move || {
            let mut reader = BufReader::new(server_end);
            let mut seen_commands = Vec::new();

            let (seq, cmd) = protocol::read_command_message(&mut reader, protocol::MAX_VERSION).unwrap();
            assert!(matches!(cmd, Command::Auth(_)));
            seen_commands.push(cmd.tag());
            let auth_reply = protocol::AuthReply { version: protocol::MAX_VERSION, use_memfd: false, use_shm: false };
            protocol::write_reply_message(reader.get_mut(), seq, &auth_reply, protocol::MAX_VERSION).unwrap();

            let (seq, cmd) = protocol::read_command_message(&mut reader, protocol::MAX_VERSION).unwrap();
            assert!(matches!(cmd, Command::SetClientName(_)));
            seen_commands.push(cmd.tag());
            protocol::write_reply_message(reader.get_mut(), seq, &protocol::SetClientNameReply { client_id: 10 }, protocol::MAX_VERSION).unwrap();

            let (seq, cmd) = protocol::read_command_message(&mut reader, protocol::MAX_VERSION).unwrap();
            assert_eq!(cmd, Command::Subscribe(SubscriptionMask::SINK_INPUT));
            seen_commands.push(cmd.tag());
            protocol::write_ack_message(reader.get_mut(), seq).unwrap();

            let (seq, cmd) = protocol::read_command_message(&mut reader, protocol::MAX_VERSION).unwrap();
            assert_eq!(cmd, Command::GetClientInfoList);
            seen_commands.push(cmd.tag());
            let clients = vec![
                client(10, &[(c"pipewire.sec.pid", b"54321\0")]),
                client(11, &[(c"pipewire.sec.pid", b"54321\0")]),
                client(12, &[(c"pipewire.sec.pid", b"99999\0"), (c"application.process.id", b"2\0")]),
            ];
            protocol::write_reply_message(reader.get_mut(), seq, &clients, protocol::MAX_VERSION).unwrap();

            let (seq, cmd) = protocol::read_command_message(&mut reader, protocol::MAX_VERSION).unwrap();
            assert_eq!(cmd, Command::GetSinkInputInfoList);
            seen_commands.push(cmd.tag());
            // Interleave an async SubscribeEvent before replying to GetSinkInputInfoList.
            let event = SubscriptionEvent {
                event_facility: SubscriptionEventFacility::SinkInput,
                event_type: protocol::SubscriptionEventType::New,
                index: Some(88),
            };
            protocol::write_command_message(reader.get_mut(), u32::MAX, &Command::SubscribeEvent(event), protocol::MAX_VERSION).unwrap();
            let inputs = vec![sink_input(5, Some(11), &[]), sink_input(6, Some(12), &[])];
            protocol::write_reply_message(reader.get_mut(), seq, &inputs, protocol::MAX_VERSION).unwrap();
            seen_commands
        });

        let mut server = Server { connection: BufReader::new(client_end), version: protocol::MAX_VERSION };
        let self_client_id = server.login().unwrap();
        assert_eq!(self_client_id, 10);
        let (selected, saw_event) = subscribe_and_list(&mut server, self_client_id, 2, NESTED_SANDBOX).unwrap();
        let order = mock.join().unwrap();
        assert_eq!(
            order,
            vec![CommandTag::Auth, CommandTag::SetClientName, CommandTag::Subscribe, CommandTag::GetClientInfoList, CommandTag::GetSinkInputInfoList]
        );
        assert_eq!(selected, BTreeSet::from([5]));
        assert!(saw_event);
    }

    #[test]
    fn startup_refuses_sandboxed_session_without_server_attested_identity() {
        let (client_end, server_end) = UnixStream::pair().unwrap();
        let mock = thread::spawn(move || {
            let mut reader = BufReader::new(server_end);
            let (seq, cmd) = protocol::read_command_message(&mut reader, protocol::MAX_VERSION).unwrap();
            assert_eq!(cmd, Command::Subscribe(SubscriptionMask::SINK_INPUT));
            protocol::write_ack_message(reader.get_mut(), seq).unwrap();

            let (seq, cmd) = protocol::read_command_message(&mut reader, protocol::MAX_VERSION).unwrap();
            assert_eq!(cmd, Command::GetClientInfoList);
            let clients = vec![client(10, &[(c"application.process.id", b"2\0")]), client(11, &[(c"application.process.id", b"2\0")])];
            protocol::write_reply_message(reader.get_mut(), seq, &clients, protocol::MAX_VERSION).unwrap();

            let (seq, cmd) = protocol::read_command_message(&mut reader, protocol::MAX_VERSION).unwrap();
            assert_eq!(cmd, Command::GetSinkInputInfoList);
            let inputs = vec![sink_input(5, Some(11), &[])];
            protocol::write_reply_message(reader.get_mut(), seq, &inputs, protocol::MAX_VERSION).unwrap();
        });

        let mut server = Server { connection: BufReader::new(client_end), version: protocol::MAX_VERSION };
        let result = subscribe_and_list(&mut server, 10, 2, SANDBOX);
        mock.join().unwrap();
        assert!(result.is_err());
    }
}
