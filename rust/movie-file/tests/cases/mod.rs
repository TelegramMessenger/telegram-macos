use movie_file::{Interleaving, Sample, Timeline, Track, TrackFormat, file_type, free_space, media_prefix, movie};
use std::fmt::Write as _;
use std::io::{self, Write};

#[derive(Clone)]
struct Rng(u64);

impl Rng {
    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        z ^ (z >> 31)
    }

    fn below(&mut self, bound: u64) -> u64 {
        self.next() % bound
    }

    fn range_i64(&mut self, low: i64, high: i64) -> i64 {
        let span = (i128::from(high) - i128::from(low) + 1) as u128;
        (i128::from(low) + (u128::from(self.next()) % span) as i128) as i64
    }
}

struct Digest {
    a: u64,
    b: u64,
}

impl Digest {
    fn new() -> Self {
        Self { a: 0xcbf2_9ce4_8422_2325, b: 0x8422_2325_cbf2_9ce4 }
    }

    fn add_u64(&mut self, value: u64) {
        self.a = (self.a ^ value).wrapping_mul(0x0000_0100_0000_01b3);
        self.b = self.b.rotate_left(13) ^ value.wrapping_mul(0x9e37_79b9_7f4a_7c15);
    }

    fn add_i64(&mut self, value: i64) {
        self.add_u64(value as u64);
    }

    fn add_bytes(&mut self, bytes: &[u8]) {
        self.add_u64(bytes.len() as u64);
        let (chunks, rem) = bytes.as_chunks::<8>();
        for chunk in chunks {
            self.add_u64(u64::from_le_bytes(*chunk));
        }
        for &byte in rem {
            self.a = (self.a ^ u64::from(byte)).wrapping_mul(0x0000_0100_0000_01b3);
            self.b = self.b.rotate_left(7) ^ u64::from(byte);
        }
    }

    fn hex(&self) -> String {
        format!("{:016x}{:016x}", self.a, self.b)
    }
}

fn hex_bytes(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len() * 2);
    for &b in bytes {
        let _ = write!(out, "{b:02x}");
    }
    out
}

pub fn run_format_case(seed: u64, detail: bool, out: &mut impl Write) -> io::Result<()> {
    let mut rng = Rng(seed.wrapping_add(0x1000));
    let mut digest = Digest::new();
    if seed == 0 {
        let widths = [-1, 0, 1, 640, 65535, 65536];
        let heights = [-1, 0, 1, 360, 65535, 65536];
        let scales = [-1, 0, 1, 90000, 1_000_000, 1_000_001];
        let configs: [&[u8]; 4] = [&[], &[0], &[1], &[1, 0x64, 0, 0x1f]];
        for &w in &widths {
            for &h in &heights {
                for &s in &scales {
                    for &c in &configs {
                        let f = TrackFormat::h264(w, h, s, c);
                        let ok = u64::from(f.is_some());
                        digest.add_u64(ok);
                        if detail {
                            writeln!(out, "h264 {w} {h} {s} {} -> {ok}", hex_bytes(c))?;
                        }
                    }
                }
            }
        }
        let rates = [-1, 0, 1, 44100, 65535, 65536];
        let chans = [-1, 0, 1, 2, 3];
        let bits = [-1, 0, 64000, i64::from(i32::MAX)];
        for &r in &rates {
            for &ch in &chans {
                for &br in &bits {
                    for &c in &configs {
                        let f = TrackFormat::aac(r, ch, br, c);
                        let ok = u64::from(f.is_some());
                        digest.add_u64(ok);
                        if detail {
                            writeln!(out, "aac {r} {ch} {br} {} -> {ok}", hex_bytes(c))?;
                        }
                    }
                }
            }
        }
    } else {
        for index in 0..50 {
            let is_video = rng.below(2) == 0;
            let cfg_len = rng.below(12) as usize;
            let cfg: Vec<u8> =
                (0..cfg_len).map(|i| if i == 0 && rng.below(2) == 0 { 1 } else { rng.below(256) as u8 }).collect();
            if is_video {
                let w = rng.range_i64(-5, 70000);
                let h = rng.range_i64(-5, 70000);
                let ts = rng.range_i64(-5, 1_100_000);
                let f = TrackFormat::h264(w, h, ts, &cfg);
                let ok = u64::from(f.is_some());
                digest.add_u64(ok);
                if detail {
                    writeln!(out, "r{index} h264 {w} {h} {ts} {} -> {ok}", hex_bytes(&cfg))?;
                }
            } else {
                let sr = rng.range_i64(-5, 70000);
                let ch = rng.range_i64(-2, 5);
                let br = rng.range_i64(-10, 500_000);
                let f = TrackFormat::aac(sr, ch, br, &cfg);
                let ok = u64::from(f.is_some());
                digest.add_u64(ok);
                if detail {
                    writeln!(out, "r{index} aac {sr} {ch} {br} {} -> {ok}", hex_bytes(&cfg))?;
                }
            }
        }
    }
    if !detail {
        writeln!(out, "format:{seed} {}", digest.hex())?;
    }
    Ok(())
}

pub fn run_boxes_case(seed: u64, detail: bool, out: &mut impl Write) -> io::Result<()> {
    let mut rng = Rng(seed.wrapping_add(0x2000));
    let mut digest = Digest::new();
    let ftyp = file_type();
    digest.add_bytes(&ftyp);
    if detail {
        writeln!(out, "ftyp {}", hex_bytes(&ftyp))?;
    }
    let fixed_counts: [i64; 14] = [
        0,
        1,
        7,
        8,
        15,
        16,
        1024,
        i64::from(u32::MAX) - 9,
        i64::from(u32::MAX) - 8,
        i64::from(u32::MAX) - 7,
        i64::from(u32::MAX),
        (1i64 << 40) - 1,
        1i64 << 40,
        1i64 << 50,
    ];
    for &bc in &fixed_counts {
        let mdat = media_prefix(bc);
        digest.add_bytes(&mdat);
        if detail {
            writeln!(out, "mdat {bc} {}", hex_bytes(&mdat))?;
        }
    }
    for index in 0..100 {
        let bc = rng.range_i64(0, 1i64 << 48);
        let mdat = media_prefix(bc);
        digest.add_bytes(&mdat);
        let free = free_space(rng.range_i64(0, i64::from(i32::MAX)));
        digest.add_bytes(&free);
        if detail {
            writeln!(out, "rnd{index} mdat={bc}:{} free={}", hex_bytes(&mdat), hex_bytes(&free))?;
        }
    }
    if !detail {
        writeln!(out, "boxes:{seed} {}", digest.hex())?;
    }
    Ok(())
}

pub fn run_timeline_case(seed: u64, detail: bool, out: &mut impl Write) -> io::Result<()> {
    let mut rng = Rng(seed.wrapping_add(0x3000));
    let mut digest = Digest::new();
    let rates: [f64; 18] = [
        f64::NAN,
        f64::INFINITY,
        f64::NEG_INFINITY,
        -1.0,
        0.0,
        1e-30,
        1e-300,
        0.5,
        24000.0 / 1001.0,
        24.0,
        25.0,
        30000.0 / 1001.0,
        30.0,
        60000.0 / 1001.0,
        60.0,
        120.0,
        240.0,
        1e9,
    ];
    let scales: [i32; 9] = [-90000, 0, 1, 1000, 24000, 30000, 48000, 90000, 1_000_000];
    let ts = scales[rng.below(scales.len() as u64) as usize];
    let rate = if rng.below(3) == 0 {
        rates[rng.below(rates.len() as u64) as usize]
    } else {
        (rng.below(240_000) as f64 + 1.0) / 1000.0
    };
    let mut tl = Timeline::new(ts, rate);
    digest.add_i64(tl.frame_ticks());
    digest.add_u64(u64::from(tl.is_resolved()));
    if detail {
        writeln!(out, "ticks ts={ts} rate={:016x} -> {}", rate.to_bits(), tl.frame_ticks())?;
    }
    let count = rng.below(40) as usize;
    let base_pts = match rng.below(4) {
        0 => 0,
        1 => rng.range_i64(-1_000_000, 1_000_000),
        2 => 1i64 << 45,
        _ => -(1i64 << 45),
    };
    let step = tl.frame_ticks().clamp(1, 90000);
    let mut pts: Vec<i64> = (0..count).map(|i| base_pts + (i as i64) * step).collect();
    let max_reorder = rng.below(6) as usize;
    if max_reorder > 0 && pts.len() > 1 {
        for i in 0..pts.len() {
            let j = (i + rng.below((max_reorder + 1) as u64) as usize).min(pts.len() - 1);
            pts.swap(i, j);
        }
    }
    let probe = rng.below((count + 2) as u64) as usize;
    let min_depth = rng.range_i64(-1, 4);
    let should_resolve = rng.below(8) != 0;
    if should_resolve {
        tl.resolve(&pts[..probe.min(pts.len())], min_depth);
        digest.add_u64(u64::from(tl.is_resolved()));
        tl.resolve(&[], 9);
    }
    for (index, &p) in pts.iter().enumerate() {
        let dts = tl.decode_time(p);
        digest.add_i64(dts);
        if detail {
            writeln!(out, "dts[{index}] pts={p} -> {dts}")?;
        }
    }
    let dur = match rng.below(4) {
        0 => 0.0,
        1 => rng.below(1000) as f64 / 1000.0,
        2 => rng.below(3600) as f64 + 0.125,
        _ => rng.below(86400) as f64,
    };
    let fps = (rng.below(240) + 1) as f64;
    let sr_list = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350, 1, 0];
    let sr = sr_list[rng.below(sr_list.len() as u64) as usize];
    let resv = Timeline::reserved_header_size(dur, fps, sr);
    digest.add_i64(resv);
    let ch = rng.range_i64(0, 6);
    let aac = Timeline::aac_decoder_configuration(sr, ch);
    digest.add_bytes(&aac);
    if detail {
        writeln!(out, "resv dur={:016x} fps={:016x} sr={sr} -> {resv}", dur.to_bits(), fps.to_bits())?;
        writeln!(out, "aac sr={sr} ch={ch} -> {}", hex_bytes(&aac))?;
    }
    let mut state = Interleaving::new();
    for step_idx in 0..32 {
        match rng.below(9) {
            0 => state.has_audio = !state.has_audio,
            1 => state.video_finished = !state.video_finished,
            2 => state.audio_finished = !state.audio_finished,
            3 => state.last_audio_time = rng.range_i64(-10, 100) as f64 * 0.25,
            4 => state.submit_frame(rng.range_i64(-10, 100) as f64 * 0.25),
            5 => state.withdraw_frame(),
            6 => state.finish_frame(),
            7 => state.raise_limit(state.encoded_frames()),
            _ => state.raise_limit(state.encoded_frames().wrapping_sub(1)),
        }
        let bits = u64::from(state.is_encoder_full())
            | (u64::from(state.accepts_video()) << 1)
            | (u64::from(state.accepts_audio()) << 2);
        digest.add_u64(bits);
        digest.add_i64(state.encoded_frames());
        digest.add_u64(state.last_video_time.to_bits());
        if detail {
            writeln!(
                out,
                "interleave[{step_idx}] bits={bits} enc={} vt={:016x}",
                state.encoded_frames(),
                state.last_video_time.to_bits()
            )?;
        }
    }
    if !detail {
        writeln!(out, "timeline:{seed} {}", digest.hex())?;
    }
    Ok(())
}

fn build_movie_tracks(seed: u64) -> Vec<Track> {
    let mut rng = Rng(seed.wrapping_add(0x4000));
    let vcfg = [1, 0x64, 0, 0x1f, 0xff, 0xe1, 0, 4, 0x67, 0x64, 0, 1, 0xac, 0xb2, 1, 0, 4, 0x68, 0xeb, 0xec, 0xb2];
    let acfg = [0x12, 0x10];
    match seed {
        0 => Vec::new(),
        1 => vec![Track::new(TrackFormat::h264(640, 360, 90000, &vcfg).unwrap())],
        2 => vec![
            Track::new(TrackFormat::h264(640, 360, 90000, &vcfg).unwrap()),
            Track::new(TrackFormat::aac(44100, 2, 64000, &acfg).unwrap()),
        ],
        3 => {
            let mut t = Track::new(TrackFormat::h264(1, 1, 90000, &vcfg).unwrap());
            t.add(
                Sample { decode_time: 0, display_delay: 0, size: 5, position: i64::from(u32::MAX), is_keyframe: true },
                i64::from(i32::MAX),
            );
            vec![t]
        }
        4 => {
            let mut t = Track::new(TrackFormat::h264(1, 1, 90000, &vcfg).unwrap());
            t.add(
                Sample {
                    decode_time: 0,
                    display_delay: 0,
                    size: 5,
                    position: i64::from(u32::MAX) + 1,
                    is_keyframe: true,
                },
                i64::from(i32::MAX) + 1,
            );
            vec![t]
        }
        5 => {
            let mut t = Track::new(TrackFormat::h264(65535, 65535, 1_000_000, &vcfg).unwrap());
            let base = (1i64 << 45) - 10_000;
            for i in 0..10 {
                t.add(
                    Sample {
                        decode_time: base + i * 1000,
                        display_delay: if i % 2 == 0 { 0 } else { i32::MAX / 2 },
                        size: i32::MAX,
                        position: (1i64 << 39) + i * i64::from(i32::MAX),
                        is_keyframe: i == 0,
                    },
                    i64::from(i32::MAX),
                );
            }
            vec![t]
        }
        6 => {
            let mut t = Track::new(TrackFormat::h264(1920, 1080, 90000, &vcfg).unwrap());
            t.add(
                Sample { decode_time: -6000, display_delay: 6000, size: 1000, position: 65584, is_keyframe: true },
                3000,
            );
            t.add(
                Sample { decode_time: -3000, display_delay: 3000, size: 1000, position: 66584, is_keyframe: false },
                3000,
            );
            t.add(Sample { decode_time: 0, display_delay: 0, size: 1000, position: 67584, is_keyframe: false }, 3000);
            t.add(
                Sample { decode_time: 3000, display_delay: -1000, size: 1000, position: 68584, is_keyframe: false },
                3000,
            );
            vec![t]
        }
        7 => {
            let mut t = Track::new(TrackFormat::h264(320, 240, 1, &vcfg).unwrap());
            t.add(
                Sample { decode_time: -(1i64 << 40), display_delay: 0, size: 10, position: 48, is_keyframe: false },
                0,
            );
            vec![t]
        }
        8 => {
            let mut t = Track::new(TrackFormat::aac(48000, 1, 0, &acfg).unwrap());
            t.add(Sample { decode_time: -2112, display_delay: 0, size: 10, position: 48, is_keyframe: true }, 1024);
            vec![t]
        }
        9 => {
            let mut t = Track::new(TrackFormat::h264(640, 360, 90000, &vcfg).unwrap());
            t.add(Sample { decode_time: 0, display_delay: 0, size: 600_000, position: 65584, is_keyframe: true }, 3000);
            t.add(
                Sample {
                    decode_time: 3000,
                    display_delay: 0,
                    size: 448_575,
                    position: 65584 + 600_000,
                    is_keyframe: false,
                },
                3000,
            );
            t.add(
                Sample {
                    decode_time: 6000,
                    display_delay: 0,
                    size: 1,
                    position: 65584 + 1_048_575,
                    is_keyframe: false,
                },
                3000,
            );
            t.add(
                Sample {
                    decode_time: 9000,
                    display_delay: 0,
                    size: 7,
                    position: 65584 + 1_048_576,
                    is_keyframe: false,
                },
                3000,
            );
            vec![t]
        }
        10..=15 => {
            let counts: [usize; 6] = [100_000, 250_000, 500_000, 1_000_000, 1_000_000, 1_000_000];
            let n = counts[(seed - 10) as usize];
            let uniform = seed == 14;
            let far = seed == 15;
            let mut t = Track::new(TrackFormat::h264(1920, 1080, 90000, &vcfg).unwrap());
            t.reserve(n);
            let mut pos = if far { i64::from(u32::MAX) - 10_000 } else { 65584 };
            let mut dts: i64 = -3000;
            for i in 0..n {
                let sz = if uniform { 512 } else { 200 + ((i * 73) % 1500) as i32 };
                let delay = if seed == 13 { ((i % 4) as i32) * 3000 } else { 0 };
                let kf = (i % 60) == 0;
                t.add(
                    Sample { decode_time: dts, display_delay: delay, size: sz, position: pos, is_keyframe: kf },
                    3000,
                );
                pos += i64::from(sz);
                if i % 500 == 499 {
                    pos += 1024;
                }
                dts += 3000;
            }
            vec![t]
        }
        _ => {
            let track_count = 1 + rng.below(3) as usize;
            let mut tracks = Vec::with_capacity(track_count);
            let mut pos: i64 = if rng.below(6) == 0 {
                i64::from(u32::MAX) - rng.below(5000) as i64
            } else {
                rng.range_i64(48, 100_000)
            };
            for ti in 0..track_count {
                let is_video = if ti == 0 { rng.below(4) != 0 } else { rng.below(4) == 0 };
                let format = if is_video {
                    let w = rng.range_i64(1, 4096);
                    let h = rng.range_i64(1, 4096);
                    let ts = [1, 1000, 24000, 30000, 90000, 1_000_000][rng.below(6) as usize];
                    TrackFormat::h264(w, h, ts, &vcfg).unwrap()
                } else {
                    let sr = [8000, 16000, 22050, 44100, 48000, 65535][rng.below(6) as usize];
                    let ch = rng.range_i64(1, 2);
                    let br = [0, 32000, 64000, 128000, 320000][rng.below(5) as usize];
                    TrackFormat::aac(sr, ch, br, &acfg).unwrap()
                };
                let mut track = Track::new(format);
                let n = match rng.below(8) {
                    0 => 0,
                    1 => 1,
                    2 => rng.below(20) as usize,
                    3..=5 => rng.below(300) as usize,
                    6 => rng.below(5000) as usize,
                    _ => rng.below(25000) as usize,
                };
                track.reserve(n);
                let uniform_size = rng.below(3) == 0;
                let fixed_size = rng.range_i64(1, 50_000) as i32;
                let all_kf = rng.below(4) == 0;
                let no_kf = !all_kf && rng.below(4) == 0;
                let has_delay = rng.below(2) == 0;
                let mut dts = match rng.below(5) {
                    0 => 0,
                    1 => -rng.range_i64(1, 20_000),
                    2 => rng.range_i64(1, 100_000),
                    3 => 1i64 << 35,
                    _ => -(1i64 << 30),
                };
                for i in 0..n {
                    let sz = if uniform_size {
                        fixed_size
                    } else if rng.below(40) == 0 {
                        rng.range_i64(500_000, 1_200_000) as i32
                    } else {
                        rng.range_i64(1, 4000) as i32
                    };
                    let delay = if has_delay { rng.range_i64(0, 18000) as i32 } else { 0 };
                    let dur = rng.range_i64(0, 6000);
                    let kf = if all_kf {
                        true
                    } else if no_kf {
                        false
                    } else {
                        i == 0 || rng.below(15) == 0
                    };
                    track.add(
                        Sample { decode_time: dts, display_delay: delay, size: sz, position: pos, is_keyframe: kf },
                        dur,
                    );
                    pos += i64::from(sz);
                    if rng.below(20) == 0 {
                        pos += rng.range_i64(1, 4096);
                    }
                    dts += rng.range_i64(1, 6000);
                }
                tracks.push(track);
            }
            tracks
        }
    }
}

pub fn run_movie_case(seed: u64, detail: bool, out: &mut impl Write) -> io::Result<()> {
    let tracks = build_movie_tracks(seed);
    let bytes = movie(&tracks);
    if detail {
        writeln!(out, "tracks {}", tracks.len())?;
        for (ti, t) in tracks.iter().enumerate() {
            writeln!(
                out,
                "track[{ti}] samples={} bytes={} end={} dur={} br={} end_ms={}",
                t.sample_count(),
                t.byte_count(),
                t.end_time(),
                t.duration(),
                t.bit_rate(),
                t.end_milliseconds()
            )?;
            for (ei, e) in t.edits().iter().enumerate() {
                writeln!(out, "track[{ti}].edit[{ei}] {} {}", e.duration, e.media_time)?;
            }
            let chunks = t.chunks();
            writeln!(out, "track[{ti}].chunks {}", chunks.len())?;
            for (ci, c) in chunks.iter().take(64).enumerate() {
                writeln!(out, "track[{ti}].chunk[{ci}] {} {}", c.position, c.sample_count)?;
            }
        }
        writeln!(out, "moov_len {}", bytes.len())?;
        for (offset, chunk) in bytes.chunks(32).enumerate() {
            writeln!(out, "moov[{:08x}] {}", offset * 32, hex_bytes(chunk))?;
        }
    } else {
        let mut digest = Digest::new();
        for t in &tracks {
            digest.add_i64(t.byte_count());
            digest.add_i64(t.end_time());
            digest.add_i64(t.duration());
            digest.add_i64(t.bit_rate());
            digest.add_i64(t.end_milliseconds());
            for e in t.edits() {
                digest.add_i64(e.duration);
                digest.add_i64(e.media_time);
            }
            for c in t.chunks() {
                digest.add_i64(c.position);
                digest.add_u64(c.sample_count as u64);
            }
        }
        digest.add_bytes(&bytes);
        writeln!(out, "movie:{seed} {} {}", bytes.len(), digest.hex())?;
    }
    Ok(())
}
