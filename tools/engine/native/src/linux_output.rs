use crate::{
    linux_microphone::{ANSWER, Server, addresses, connect, is_denied},
    retime::{FASTEST, Retime, SLOWEST},
    sound::lock,
};
use pulseaudio::protocol::{self, Command, Prop, ProtocolError, SubscriptionEventFacility, SubscriptionEventType, SubscriptionMask};
use safer_ffi::{prelude::*, slice};
use std::{
    collections::BTreeMap,
    env,
    ffi::CString,
    io::{BufRead, BufReader, ErrorKind, Read, Write},
    net::Shutdown,
    os::unix::net::UnixStream,
    path::PathBuf,
    sync::{Arc, Mutex},
    thread,
};

const DENIED: i32 = 1;
const UNAVAILABLE: i32 = 2;
const LIVE: i32 = 0;
const LOST: i32 = 1;
const GONE: i32 = 2;
const AHEAD_MS: usize = 50;
const REQUEST_MS: usize = 10;
const LARGEST: u32 = 1 << 20;
const LONGEST: usize = 2;

type Wants = extern "C" fn(u32);

struct Stream {
    lost: bool,
    closed: bool,
    asked: usize,
    speed: f64,
    gain: f32,
    applied: f32,
    queue: Retime,
    sent: f64,
}

struct Output {
    id: u32,
    wants: Wants,
    channel: u32,
    version: u16,
    rate: u32,
    channels: usize,
    target: usize,
    stream: Mutex<Stream>,
    writer: Mutex<UnixStream>,
    hangup: UnixStream,
}

static OUTPUTS: Mutex<BTreeMap<u32, Arc<Output>>> = Mutex::new(BTreeMap::new());
static WATCHES: Mutex<BTreeMap<u32, UnixStream>> = Mutex::new(BTreeMap::new());

fn find(id: u32) -> Option<Arc<Output>> {
    lock(&OUTPUTS).get(&id).cloned()
}

fn server() -> Result<Server, ProtocolError> {
    let connection = connect(&addresses(|name| env::var(name).ok()))?;
    connection.set_read_timeout(Some(ANSWER))?;
    let mut server = Server { connection: BufReader::new(connection), version: protocol::MAX_VERSION };
    server.login()?;
    Ok(server)
}

pub(crate) fn is_served(addresses: &[PathBuf]) -> bool {
    addresses.iter().any(|path| mio::net::UnixStream::connect(path).map_or_else(|error| error.kind() == ErrorKind::WouldBlock, |_| true))
}

fn is_plain(speed: f64) -> bool {
    (speed - 1.).abs() < 0.001
}

fn level(stream: &mut Stream, samples: &mut [i16], channels: usize) {
    let (from, to) = (stream.applied, stream.gain);
    stream.applied = to;
    if from == 1. && to == 1. {
        return;
    }
    let frames = (samples.len() / channels) as f32;
    for (index, frame) in samples.chunks_mut(channels).enumerate() {
        let gain = from + (to - from) * (index + 1) as f32 / frames;
        for sample in frame {
            *sample = (f32::from(*sample) * gain).round().clamp(-32768., 32767.) as i16;
        }
    }
}

impl Output {
    fn tell(&self, command: &Command) -> bool {
        protocol::write_command_message(&mut *lock(&self.writer), 0, command, self.version).is_ok()
    }

    fn lose(&self, stream: &mut Stream) {
        stream.lost = true;
        let _ = self.hangup.shutdown(Shutdown::Both);
    }

    fn send(&self, stream: &mut Stream) {
        let frame = self.channels * 2;
        let frames = stream.asked / frame;
        if stream.lost || stream.closed || frames == 0 {
            return;
        }
        let mut samples = Vec::with_capacity(frames * self.channels);
        let count = if is_plain(stream.speed) { stream.queue.plain(frames, &mut samples) } else { stream.queue.stretched(stream.speed, frames, &mut samples) };
        if count == 0 {
            return;
        }
        level(stream, &mut samples, self.channels);
        let header = protocol::Descriptor { length: (count * frame) as u32, channel: self.channel, offset: 0, flags: protocol::DescriptorFlags::empty() };
        let mut message = Vec::with_capacity(count * frame + 20);
        let sound = samples.iter().flat_map(|sample| sample.to_le_bytes());
        if protocol::write_descriptor(&mut message, &header).is_err() || message.write_all(&sound.collect::<Vec<_>>()).is_err() || lock(&self.writer).write_all(&message).is_err() {
            self.lose(stream);
            return;
        }
        stream.asked -= count * frame;
        stream.sent += count as f64 * stream.speed / f64::from(self.rate);
    }

    fn request(&self, length: u32) {
        let mut stream = lock(&self.stream);
        stream.asked = (stream.asked + length as usize).min(LARGEST as usize);
        drop(stream);
        (self.wants)(self.id);
    }

    fn follow(&self, input: &mut impl BufRead) {
        let mut message = Vec::new();
        while let Ok(header) = protocol::read_descriptor(input) {
            if header.length > LARGEST {
                break;
            }
            message.resize(header.length as usize, 0);
            if input.read_exact(&mut message).is_err() {
                break;
            }
            if header.channel != u32::MAX {
                continue;
            }
            match Command::read_tag_prefixed(&mut message.as_slice(), self.version) {
                Ok((_, Command::Request(request))) if request.channel == self.channel => self.request(request.length),
                Ok((_, Command::PlaybackStreamKilled(channel))) if channel == self.channel => break,
                _ => {}
            }
        }
        let mut stream = lock(&self.stream);
        if !stream.closed {
            self.lose(&mut stream);
        }
        drop(stream);
        (self.wants)(self.id);
    }

    fn put(&self, bytes: &[u8]) -> isize {
        let mut stream = lock(&self.stream);
        if stream.closed || stream.lost {
            return -1;
        }
        let frame = self.channels * 2;
        if stream.queue.queued() * frame > self.rate as usize * frame * LONGEST {
            return 0;
        }
        let whole = bytes.len() / frame * frame;
        let samples = bytes[..whole].as_chunks::<2>().0.iter().copied().map(i16::from_le_bytes).collect::<Vec<_>>();
        stream.queue.push(&samples);
        self.send(&mut stream);
        if stream.lost { -1 } else { whole as isize }
    }

    fn need(&self) -> usize {
        let stream = lock(&self.stream);
        if stream.lost || stream.closed {
            return 0;
        }
        let frames = stream.asked / (self.channels * 2);
        let wanted = if is_plain(stream.speed) { frames.saturating_sub(stream.queue.queued()) } else { stream.queue.needed(stream.speed, frames) };
        wanted * self.channels * 2
    }

    fn run(&self, running: bool) {
        let mut stream = lock(&self.stream);
        if stream.closed || stream.lost {
            return;
        }
        if !self.tell(&Command::CorkPlaybackStream(protocol::CorkStreamParams { channel: self.channel, cork: !running })) {
            self.lose(&mut stream);
        } else if running {
            self.send(&mut stream);
        }
    }

    fn flush(&self) {
        let mut stream = lock(&self.stream);
        if stream.closed || stream.lost {
            return;
        }
        stream.queue.clear();
        stream.sent = 0.;
        if !self.tell(&Command::FlushPlaybackStream(self.channel)) {
            self.lose(&mut stream);
        }
    }

    fn played(&self) -> f64 {
        let stream = lock(&self.stream);
        let heard = self.target.saturating_sub(stream.asked) / (self.channels * 2);
        (stream.sent - heard as f64 * stream.speed / f64::from(self.rate)).max(0.)
    }

    fn state(&self) -> i32 {
        let stream = lock(&self.stream);
        if stream.closed {
            GONE
        } else if stream.lost {
            LOST
        } else {
            LIVE
        }
    }

    fn close(&self) {
        let mut stream = lock(&self.stream);
        stream.closed = true;
        drop(stream);
        let _ = self.hangup.shutdown(Shutdown::Both);
    }
}

fn start(id: u32, rate: u32, channels: u32, wants: Wants) -> Result<(), ProtocolError> {
    if !(4000..=192_000).contains(&rate) || !(1..=2).contains(&channels) {
        return Err(ProtocolError::Invalid("format".into()));
    }
    let mut server = server()?;
    let frame = channels as usize * 2;
    let target = rate as usize * frame * AHEAD_MS / 1000;
    let mut props = protocol::Props::new();
    props.set(Prop::MediaRole, c"music");
    props.set(Prop::MediaName, c"Telegram");
    let reply: protocol::CreatePlaybackStreamReply = server.ask(&Command::CreatePlaybackStream(protocol::PlaybackStreamParams {
        sample_spec: protocol::SampleSpec { format: protocol::SampleFormat::S16Le, channels: channels as u8, sample_rate: rate },
        channel_map: if channels == 1 { protocol::ChannelMap::mono() } else { protocol::ChannelMap::stereo() },
        buffer_attr: protocol::stream::BufferAttr {
            max_length: (target * 4) as u32,
            target_length: target as u32,
            pre_buffering: target as u32,
            minimum_request_length: (rate as usize * frame * REQUEST_MS / 1000) as u32,
            fragment_size: u32::MAX,
        },
        flags: protocol::stream::StreamFlags { start_corked: true, adjust_latency: true, ..Default::default() },
        props,
        ..Default::default()
    }))?;
    let connection = server.connection.get_ref();
    connection.set_read_timeout(None)?;
    connection.set_write_timeout(Some(ANSWER))?;
    let stream =
        Stream { lost: false, closed: false, asked: reply.requested_bytes as usize, speed: 1., gain: 1., applied: 1., queue: Retime::new(rate, channels as usize), sent: 0. };
    let output = Arc::new(Output {
        id,
        wants,
        channel: reply.channel,
        version: server.version,
        rate,
        channels: channels as usize,
        target,
        stream: Mutex::new(stream),
        writer: Mutex::new(connection.try_clone()?),
        hangup: connection.try_clone()?,
    });
    lock(&OUTPUTS).insert(id, output.clone());
    thread::Builder::new().name("output".into()).spawn(move || output.follow(&mut server.connection)).map(drop).inspect_err(|_| drop(lock(&OUTPUTS).remove(&id)))?;
    Ok(())
}

fn text(value: &protocol::SinkInfo) -> String {
    let clean = |text: String| text.chars().map(|letter| if letter.is_control() { ' ' } else { letter }).collect::<String>();
    let description = value.description.as_ref().map(|text| text.to_string_lossy().into_owned()).unwrap_or_default();
    format!("{}\t{}", clean(value.name.to_string_lossy().into_owned()), clean(description))
}

fn list() -> Result<String, ProtocolError> {
    let mut server = server()?;
    let sinks: Vec<protocol::SinkInfo> = server.ask(&Command::GetSinkInfoList)?;
    let main = server.ask::<protocol::ServerInfo>(&Command::GetServerInfo)?.default_sink_name;
    Ok(sinks.iter().map(|sink| format!("{}\t{}\n", if Some(&sink.name) == main.as_ref() { '*' } else { '-' }, text(sink))).collect())
}

fn default_sink() -> Result<Option<CString>, ProtocolError> {
    Ok(server()?.ask::<protocol::ServerInfo>(&Command::GetServerInfo)?.default_sink_name)
}

fn matters(event: &protocol::SubscriptionEvent) -> bool {
    match event.event_facility {
        SubscriptionEventFacility::Server => event.event_type == SubscriptionEventType::Changed,
        SubscriptionEventFacility::Sink => event.event_type != SubscriptionEventType::Changed,
        _ => false,
    }
}

fn observe(id: u32, mut server: Server, mut current: Option<CString>, changed: Wants) {
    let (mut message, input) = (Vec::new(), &mut server.connection);
    while let Ok(header) = protocol::read_descriptor(input) {
        if header.length > LARGEST {
            break;
        }
        message.resize(header.length as usize, 0);
        if input.read_exact(&mut message).is_err() {
            break;
        }
        let Ok((_, Command::SubscribeEvent(event))) = Command::read_tag_prefixed(&mut message.as_slice(), server.version) else { continue };
        if !matters(&event) {
            continue;
        }
        let Ok(now) = default_sink() else { continue };
        if now != current {
            current = now;
            if lock(&WATCHES).contains_key(&id) {
                changed(id);
            }
        }
    }
    lock(&WATCHES).remove(&id);
}

fn watch(id: u32, changed: Wants) -> Result<(), ProtocolError> {
    let mut server = server()?;
    let current = server.ask::<protocol::ServerInfo>(&Command::GetServerInfo)?.default_sink_name;
    protocol::write_command_message(server.connection.get_mut(), 0, &Command::Subscribe(SubscriptionMask::SERVER | SubscriptionMask::SINK), server.version)?;
    server.connection.get_ref().set_read_timeout(None)?;
    lock(&WATCHES).insert(id, server.connection.get_ref().try_clone()?);
    thread::Builder::new().name("outputs".into()).spawn(move || observe(id, server, current, changed)).map(drop).inspect_err(|_| drop(lock(&WATCHES).remove(&id)))?;
    Ok(())
}

#[ffi_export]
pub fn client_output_served() -> bool {
    is_served(&addresses(|name| env::var(name).ok()))
}

#[ffi_export]
pub fn client_output_open(id: u32, rate: u32, channels: u32, wants: Wants) -> i32 {
    match start(id, rate, channels, wants) {
        Ok(()) => 0,
        Err(error) if is_denied(&error) => DENIED,
        Err(_) => UNAVAILABLE,
    }
}

#[ffi_export]
pub fn client_output_need(id: u32) -> usize {
    find(id).map_or(0, |output| output.need())
}

#[ffi_export]
pub fn client_output_put(id: u32, samples: slice::Ref<'_, u8>) -> isize {
    find(id).map_or(-1, |output| output.put(&samples))
}

#[ffi_export]
pub fn client_output_run(id: u32, running: bool) {
    if let Some(output) = find(id) {
        output.run(running);
    }
}

#[ffi_export]
pub fn client_output_flush(id: u32) {
    if let Some(output) = find(id) {
        output.flush();
    }
}

#[ffi_export]
pub fn client_output_gain(id: u32, gain: f32) {
    if let Some(output) = find(id) {
        lock(&output.stream).gain = if gain.is_finite() { gain.clamp(0., 4.) } else { 1. };
    }
}

#[ffi_export]
pub fn client_output_speed(id: u32, speed: f64) {
    if let Some(output) = find(id) {
        let mut stream = lock(&output.stream);
        if speed.is_finite() {
            stream.speed = speed.clamp(SLOWEST, FASTEST);
        }
    }
}

#[ffi_export]
pub fn client_output_state(id: u32) -> i32 {
    find(id).map_or(GONE, |output| output.state())
}

#[ffi_export]
pub fn client_output_played(id: u32) -> f64 {
    find(id).map_or(0., |output| output.played())
}

#[ffi_export]
pub fn client_output_close(id: u32) {
    if let Some(output) = lock(&OUTPUTS).remove(&id) {
        output.close();
    }
}

#[ffi_export]
pub fn client_output_watch(id: u32, changed: Wants) -> i32 {
    match watch(id, changed) {
        Ok(()) => 0,
        Err(error) if is_denied(&error) => DENIED,
        Err(_) => UNAVAILABLE,
    }
}

#[ffi_export]
pub fn client_output_unwatch(id: u32) {
    if let Some(connection) = lock(&WATCHES).remove(&id) {
        let _ = connection.shutdown(Shutdown::Both);
    }
}

#[ffi_export]
pub fn client_output_devices(mut names: slice::Mut<'_, u8>) -> isize {
    let Ok(devices) = list() else { return -1 };
    let count = devices.len().min(names.len());
    names.iter_mut().zip(devices.bytes()).for_each(|(to, from)| *to = from);
    count as isize
}

#[cfg(test)]
mod live;

#[cfg(test)]
mod tests {
    use super::*;
    use std::{
        os::unix::net::UnixListener,
        sync::atomic::{AtomicUsize, Ordering},
        time::{Duration, Instant},
    };

    extern "C" fn nothing(_: u32) {}

    fn output(channels: usize) -> (Arc<Output>, UnixStream) {
        let (near, far) = UnixStream::pair().unwrap();
        let stream = Stream { lost: false, closed: false, asked: 0, speed: 1., gain: 1., applied: 1., queue: Retime::new(48_000, channels), sent: 0. };
        let output = Output {
            id: 1,
            wants: nothing,
            channel: 7,
            version: protocol::MAX_VERSION,
            rate: 48_000,
            channels,
            target: 48_000 * channels * 2 * AHEAD_MS / 1000,
            stream: Mutex::new(stream),
            writer: Mutex::new(near.try_clone().unwrap()),
            hangup: near,
        };
        (Arc::new(output), far)
    }

    fn sound(samples: &[i16]) -> Vec<u8> {
        samples.iter().flat_map(|sample| sample.to_le_bytes()).collect()
    }

    fn blocks(connection: &mut UnixStream) -> Vec<(u32, Vec<i16>)> {
        connection.set_nonblocking(true).unwrap();
        let mut bytes = Vec::new();
        let _ = connection.read_to_end(&mut bytes);
        let mut input = bytes.as_slice();
        let mut found = Vec::new();
        while !input.is_empty() {
            let header = protocol::read_descriptor(&mut input).unwrap();
            let (body, rest) = input.split_at(header.length as usize);
            input = rest;
            if header.channel != u32::MAX {
                found.push((header.channel, body.as_chunks::<2>().0.iter().copied().map(i16::from_le_bytes).collect()));
            }
        }
        found
    }

    #[test]
    fn what_the_server_asked_for_is_answered_in_order_and_no_more() {
        let (output, mut server) = output(2);
        output.stream.lock().unwrap().asked = 12;
        assert_eq!(output.need(), 12);
        assert_eq!(output.put(&sound(&[1, 2, 3, 4, 5, 6, 7, 8])), 16);
        assert_eq!(blocks(&mut server), [(7, vec![1, 2, 3, 4, 5, 6])]);
        assert_eq!((output.need(), lock(&output.stream).queue.queued()), (0, 1));
        lock(&output.stream).asked = 8;
        assert_eq!(output.need(), 4);
        assert_eq!(output.put(&sound(&[9, 10, 11])), 4);
        assert_eq!(blocks(&mut server), [(7, vec![7, 8, 9, 10])]);
    }

    #[test]
    fn a_corked_stream_is_filled_ahead_so_that_it_starts_without_a_gap() {
        let (output, mut server) = output(1);
        lock(&output.stream).asked = 8;
        output.run(false);
        assert_eq!((output.need(), output.put(&sound(&[1, 2, 3, 4]))), (8, 8));
        assert_eq!(blocks(&mut server), [(7, vec![1, 2, 3, 4])]);
        output.run(true);
        assert_eq!(blocks(&mut server), []);
    }

    #[test]
    fn a_flush_forgets_what_was_queued_and_still_owes_what_was_asked() {
        let (output, mut server) = output(1);
        lock(&output.stream).asked = 4;
        output.put(&sound(&[1, 2, 3, 4, 5, 6]));
        output.flush();
        let stream = lock(&output.stream);
        assert_eq!((stream.asked, stream.queue.queued(), stream.sent), (0, 0, 0.));
        drop(stream);
        assert_eq!(output.put(&sound(&[7, 8])), 4);
        assert_eq!(blocks(&mut server), [(7, vec![1, 2])]);
        lock(&output.stream).asked = 4;
        output.flush();
        assert_eq!((output.need(), output.put(&sound(&[9, 10]))), (4, 4));
        assert_eq!(blocks(&mut server), [(7, vec![9, 10])]);
    }

    #[test]
    fn gain_changes_smoothly_inside_one_block_and_is_kept_for_the_next() {
        let (output, mut server) = output(1);
        {
            let mut stream = lock(&output.stream);
            (stream.asked, stream.gain) = (8, 0.);
        }
        output.put(&sound(&[1000; 4]));
        let mut heard = blocks(&mut server).remove(0).1;
        assert_eq!(heard, [750, 500, 250, 0]);
        lock(&output.stream).asked = 4;
        output.put(&sound(&[1000, 1000]));
        heard = blocks(&mut server).remove(0).1;
        assert_eq!(heard, [0, 0]);
    }

    #[test]
    fn a_stretched_stream_asks_for_more_than_it_plays() {
        let (output, mut server) = output(2);
        {
            let mut stream = lock(&output.stream);
            (stream.asked, stream.speed) = (4 * 4_800, 2.);
        }
        let wanted = output.need();
        assert!(wanted > 4 * 4_800 * 3 / 2 && wanted < 4 * 4_800 * 5 / 2, "{wanted}");
        let mut supplied = 0;
        while supplied < wanted {
            supplied += output.put(&sound(&vec![300; 960])) as usize;
        }
        assert_eq!(blocks(&mut server).iter().map(|block| block.1.len()).sum::<usize>(), 2 * 4_800);
        assert!(output.played() > 0.);
    }

    #[test]
    fn a_stretched_tone_keeps_its_pitch_and_the_ratio_through_the_output() {
        let (output, mut server) = output(2);
        let tone = |frame: usize| (12_000. * (std::f32::consts::TAU * 440. * (frame as f32 / 48_000.)).sin()) as i16;
        let (mut fed, mut heard) = (0usize, Vec::new());
        for round in 0..300 {
            lock(&output.stream).speed = 1.5;
            lock(&output.stream).asked += [960, 480, 1920, 3840, 1200][round % 5];
            let wanted = output.need() / 4;
            let samples = (fed..fed + wanted).flat_map(|frame| [tone(frame); 2]).collect::<Vec<_>>();
            fed += wanted;
            output.put(&sound(&samples));
            heard.extend(blocks(&mut server).into_iter().flat_map(|block| block.1));
        }
        let frames = heard.len() / 2;
        let crossings = heard.chunks(2).map(|frame| frame[0]).collect::<Vec<_>>().windows(2).filter(|pair| pair[0] < 0 && pair[1] >= 0).count();
        let pitch = crossings as f64 / (frames as f64 / 48_000.);
        let ratio = fed as f64 / frames as f64;
        assert!((ratio - 1.5).abs() < 0.03 && (pitch - 440.).abs() < 8., "fed {fed} heard {frames} ratio {ratio} pitch {pitch}");
    }

    #[test]
    fn a_stream_that_is_fed_without_being_asked_stays_bounded() {
        let (output, _server) = output(1);
        let total = (0..200).map(|_| output.put(&sound(&[0; 4_800]))).sum::<isize>();
        assert!(total as usize <= 48_000 * 2 * 2 + 9_600, "{total}");
        assert!(total > 0);
    }

    #[test]
    fn a_stream_that_ends_is_lost_but_the_end_is_told_once_and_a_closed_one_is_not_lost() {
        static TOLD: AtomicUsize = AtomicUsize::new(0);
        extern "C" fn told(_: u32) {
            TOLD.fetch_add(1, Ordering::Relaxed);
        }
        let (mut output, _server) = output(1);
        Arc::get_mut(&mut output).unwrap().wants = told;
        let mut ended: &[u8] = &[];
        output.follow(&mut ended);
        assert_eq!((output.state(), output.put(&[0, 0]), TOLD.load(Ordering::Relaxed)), (LOST, -1, 1));
        let (closed, _server) = self::output(1);
        closed.close();
        let mut ended: &[u8] = &[];
        closed.follow(&mut ended);
        assert_eq!(closed.state(), GONE);
    }

    fn message(command: Command) -> Vec<u8> {
        let mut bytes = Vec::new();
        protocol::write_command_message(&mut bytes, u32::MAX, &command, protocol::MAX_VERSION).unwrap();
        bytes
    }

    #[test]
    fn requests_of_this_stream_are_counted_and_others_are_ignored() {
        static WANTED: AtomicUsize = AtomicUsize::new(0);
        extern "C" fn wanted(_: u32) {
            WANTED.fetch_add(1, Ordering::Relaxed);
        }
        let (mut output, _server) = output(1);
        Arc::get_mut(&mut output).unwrap().wants = wanted;
        let request = |channel, length| message(Command::Request(protocol::Request { channel, length }));
        let bytes = [request(7, 960), request(8, 5), request(7, 480), message(Command::Underflow(protocol::Underflow { channel: 7, offset: 0 })), request(7, 1)].concat();
        let mut input = bytes.as_slice();
        output.follow(&mut input);
        assert_eq!(lock(&output.stream).asked, 960 + 480 + 1);
        assert_eq!(WANTED.load(Ordering::Relaxed), 3 + 1);
    }

    #[test]
    fn a_killed_stream_ends_the_following() {
        let (output, _server) = output(1);
        let bytes = [message(Command::PlaybackStreamKilled(7)), message(Command::Request(protocol::Request { channel: 7, length: 99 }))].concat();
        let mut input = bytes.as_slice();
        output.follow(&mut input);
        assert_eq!((output.state(), lock(&output.stream).asked, !input.is_empty()), (LOST, 0, true));
    }

    #[test]
    fn a_message_that_is_too_large_ends_the_following() {
        let (output, _server) = output(1);
        let mut header = message(Command::Started(7));
        header[..4].copy_from_slice(&(LARGEST + 1).to_be_bytes());
        output.follow(&mut header.as_slice());
        assert_eq!(output.state(), LOST);
    }

    #[test]
    fn a_server_that_is_not_there_is_seen_without_waiting_and_a_later_one_is_found() {
        let folder = env::temp_dir().join(format!("sound-{}", std::process::id()));
        std::fs::create_dir_all(&folder).unwrap();
        let path = folder.join("native");
        let _ = std::fs::remove_file(&path);
        let addresses = [path.clone()];
        assert!(!is_served(&addresses) && !is_served(&[]));
        let listener = UnixListener::bind(&path).unwrap();
        let start = Instant::now();
        assert!((0..5_000).all(|_| is_served(&addresses)));
        assert!(start.elapsed() < Duration::from_secs(2), "{:?}", start.elapsed());
        drop(listener);
        assert!(!is_served(&addresses));
        std::fs::remove_dir_all(&folder).unwrap();
    }

    #[test]
    fn a_server_that_stops_answering_loses_the_output_and_holds_no_call() {
        let (output, server) = output(2);
        lock(&output.writer).set_write_timeout(Some(Duration::from_millis(50))).unwrap();
        lock(&output.stream).asked = 1 << 24;
        let start = Instant::now();
        while output.state() == LIVE && start.elapsed() < Duration::from_secs(10) {
            output.put(&sound(&[0; 4_800]));
        }
        assert_eq!((output.state(), output.put(&[0; 4]), output.need()), (LOST, -1, 0));
        output.run(false);
        output.flush();
        output.close();
        assert!(start.elapsed() < Duration::from_secs(2), "{:?}", start.elapsed());
        drop(server);
    }

    #[test]
    fn an_unwanted_format_is_refused_before_a_server_is_asked() {
        assert_eq!([0, 3, 5].map(|channels| client_output_open(1, 48_000, channels, nothing)), [UNAVAILABLE; 3]);
        assert_eq!(client_output_open(1, 100, 1, nothing), UNAVAILABLE);
        assert_eq!((client_output_state(404), client_output_need(404), client_output_put(404, (&[0u8; 2][..]).into())), (GONE, 0, -1));
    }

    #[test]
    fn an_event_matters_when_the_default_may_have_moved() {
        let event = |event_facility, event_type| protocol::SubscriptionEvent { event_facility, event_type, index: None };
        assert!(matters(&event(SubscriptionEventFacility::Server, SubscriptionEventType::Changed)));
        assert!(matters(&event(SubscriptionEventFacility::Sink, SubscriptionEventType::Removed)));
        assert!(matters(&event(SubscriptionEventFacility::Sink, SubscriptionEventType::New)));
        assert!(!matters(&event(SubscriptionEventFacility::Sink, SubscriptionEventType::Changed)));
        assert!(!matters(&event(SubscriptionEventFacility::SinkInput, SubscriptionEventType::New)));
    }
}
