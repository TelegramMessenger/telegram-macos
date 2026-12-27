use telegram_wav_pcm::Limits;

pub struct Case {
    pub extension: &'static str,
    pub data: Vec<u8>,
    pub limits: Limits,
}
fn chunk(id: &[u8; 4], bytes: &[u8]) -> Vec<u8> {
    let mut x = id.to_vec();
    x.extend_from_slice(&(bytes.len() as u32).to_le_bytes());
    x.extend_from_slice(bytes);
    if bytes.len() % 2 != 0 {
        x.push(0);
    }
    x
}
fn riff(parts: &[Vec<u8>]) -> Vec<u8> {
    let mut x = b"RIFF".to_vec();
    let n = 4 + parts.iter().map(Vec::len).sum::<usize>();
    x.extend_from_slice(&(n as u32).to_le_bytes());
    x.extend_from_slice(b"WAVE");
    for p in parts {
        x.extend_from_slice(p);
    }
    x
}
fn fmt(tag: u16, channels: u16, rate: u32, bits: u16, valid: Option<u16>) -> Vec<u8> {
    let mut x = Vec::new();
    let align = channels * (bits / 8);
    x.extend_from_slice(&if valid.is_some() { 0xfffeu16 } else { tag }.to_le_bytes());
    x.extend_from_slice(&channels.to_le_bytes());
    x.extend_from_slice(&rate.to_le_bytes());
    x.extend_from_slice(&(rate * align as u32).to_le_bytes());
    x.extend_from_slice(&align.to_le_bytes());
    x.extend_from_slice(&bits.to_le_bytes());
    if let Some(valid) = valid {
        x.extend_from_slice(&22u16.to_le_bytes());
        x.extend_from_slice(&valid.to_le_bytes());
        x.extend_from_slice(&0u32.to_le_bytes());
        x.extend_from_slice(&tag.to_le_bytes());
        x.extend_from_slice(&[0, 0, 0, 0, 0x10, 0, 0x80, 0, 0, 0xaa, 0, 0x38, 0x9b, 0x71]);
    }
    chunk(b"fmt ", &x)
}
fn next(s: &mut u64) -> u64 {
    *s ^= *s << 13;
    *s ^= *s >> 7;
    *s ^= *s << 17;
    *s
}
pub fn corpus() -> Vec<Case> {
    let mut s = 0x9e3779b97f4a7c15u64;
    let mut out = Vec::new();
    let formats = [(1, 8), (1, 16), (1, 24), (1, 32), (3, 32), (3, 64)];
    for i in 0..1200 {
        let (tag, bits) = formats[i % 6];
        let channels = (i % 8 + 1) as u16;
        let rate = [8000, 16000, 22050, 44100, 48000, 96000, 192000][i % 7];
        let valid = if i % 3 == 0 { Some(bits) } else { None };
        let frame_count = i % 47;
        let mut bytes = Vec::new();
        for j in 0..frame_count * channels as usize {
            let b = next(&mut s);
            let edge = [
                0u64,
                1,
                0x80000000,
                0x7f800000,
                0xff800000,
                0x7fc00000,
                0x8000000000000000,
                0x7ff0000000000000,
                0xfff0000000000000,
                0x7ff8000000000000,
                u64::MAX,
            ];
            let key = if j % 4 == 0 { edge[j % edge.len()] } else { b };
            bytes.extend_from_slice(&key.to_le_bytes()[..(bits / 8) as usize]);
        }
        let format = fmt(tag, channels, rate, bits, valid);
        let sample = chunk(b"data", &bytes);
        let junk = chunk(b"LIST", &[0, 1, 2]);
        let variants = [
            riff(&[format.clone(), junk.clone(), sample.clone()]),
            riff(&[sample.clone(), format.clone()]),
            riff(&[format.clone(), format.clone(), sample.clone()]),
            riff(&[format.clone(), sample.clone(), sample.clone()]),
            riff(&[format.clone()]),
            riff(&[format, sample]),
        ];
        let limits = match i % 5 {
            0 => Limits::PLUGIN,
            1 => Limits::UNTRUSTED,
            2 => Limits::STANDARD,
            3 => Limits {
                max_channels: 8,
                max_sample_rate: 192000,
                ..Limits::STANDARD
            },
            _ => Limits {
                max_file_bytes: 400,
                max_seconds: 0.0007,
                max_payload_bytes: 140,
                min_sample_rate: 16000,
                max_sample_rate: 48000,
                max_channels: 4,
            },
        };
        let good = variants[0].clone();
        for (k, data) in variants.into_iter().enumerate() {
            out.push(Case {
                extension: if k == 4 && i % 4 == 0 { "WAV" } else { "wav" },
                data,
                limits,
            });
        }
        for j in 0..4 {
            let mut data = good.clone();
            for _ in 0..(1 + (next(&mut s) % 4)) {
                let idx = (next(&mut s) % data.len() as u64) as usize;
                data[idx] = next(&mut s) as u8;
            }
            if j == 3 {
                let len = (next(&mut s) % data.len() as u64) as usize;
                data.truncate(len);
            }
            out.push(Case {
                extension: if j == 2 && i % 7 == 0 { "mp3" } else { "wav" },
                data,
                limits,
            });
        }
    }
    for max in [0, 1, 8, 15, 16, 17, 19, 20, 21, 24, 28, 44, 1024] {
        for frames in [0, 1, 2, 3] {
            let data = riff(&[
                fmt(1, 1, 8000, 16, None),
                chunk(b"data", &vec![0; frames * 2]),
            ]);
            out.push(Case {
                extension: "wav",
                data,
                limits: Limits {
                    max_payload_bytes: max,
                    ..Limits::PLUGIN
                },
            });
        }
    }
    out
}
pub fn boundary_corpus() -> Vec<Case> {
    let mut cases = Vec::new();
    for (limits, frames, rate, bits) in [
        (Limits::PLUGIN, 480000, 8000, 16),
        (Limits::UNTRUSTED, 64000, 8000, 16),
        (Limits::STANDARD, 4800000, 8000, 8),
        (
            Limits::PLUGIN,
            (Limits::PLUGIN.max_file_bytes as usize - 44) / 2,
            48000,
            16,
        ),
        (
            Limits::UNTRUSTED,
            (Limits::UNTRUSTED.max_file_bytes as usize - 44) / 2,
            48000,
            16,
        ),
        (
            Limits {
                max_payload_bytes: 400016,
                ..Limits::PLUGIN
            },
            100000,
            48000,
            16,
        ),
    ] {
        for n in [frames - 1, frames, frames + 1] {
            cases.push(Case {
                extension: "WAV",
                data: riff(&[
                    fmt(1, 1, rate, bits, None),
                    chunk(b"data", &vec![0; n * (bits as usize / 8)]),
                ]),
                limits,
            });
        }
    }
    for (tag, bits) in [(1, 8), (1, 16), (1, 24), (1, 32), (3, 32), (3, 64)] {
        for c in 1..=8 {
            for extensible in [false, true] {
                for rate in [8000, 48000, 192000] {
                    let edge = [
                        0u64,
                        u64::MAX,
                        0x80,
                        0x8000,
                        0x0080_0000,
                        0x8000_0000,
                        0x7fff_ffff,
                        0x7f80_0000,
                        0xff80_0000,
                        0x7fc0_0000,
                        0x8000_0000_0000_0000,
                        0x7ff0_0000_0000_0000,
                        0xfff0_0000_0000_0000,
                        0x7ff8_0000_0000_0000,
                        0x4014_0000_0000_0000,
                        0xc014_0000_0000_0000,
                        0x40a0_0000,
                        0xc0a0_0000,
                    ];
                    let bytes: Vec<u8> = edge
                        .iter()
                        .cycle()
                        .take(edge.len() * c as usize)
                        .flat_map(|x| x.to_le_bytes()[..(bits / 8) as usize].to_vec())
                        .collect();
                    cases.push(Case {
                        extension: "wav",
                        data: riff(&[
                            fmt(tag, c, rate, bits, extensible.then_some(bits)),
                            chunk(b"data", &bytes),
                        ]),
                        limits: Limits {
                            max_channels: 8,
                            max_sample_rate: 192000,
                            ..Limits::STANDARD
                        },
                    });
                }
            }
        }
    }
    cases
}

pub fn directed_invalid_corpus() -> Vec<Case> {
    let mut cases = Vec::new();
    for (tag, bits) in [(1, 8), (1, 16), (1, 24), (1, 32), (3, 32), (3, 64)] {
        let f = fmt(tag, 2, 48000, bits, Some(bits));
        let sample = chunk(b"data", &vec![0; bits as usize]);
        for (off, value) in [
            (8 + 16, 0),
            (8 + 16, 21),
            (8 + 18, 0),
            (8 + 18, 255),
            (8 + 28, 255),
            (8 + 39, 255),
            (8 + 24, 7),
            (8 + 2, 0),
            (8 + 4, 0),
            (8 + 12, 0),
        ] {
            let mut field = f.clone();
            field[off] = value;
            cases.push(Case {
                extension: "wav",
                data: riff(&[field, sample.clone()]),
                limits: Limits::PLUGIN,
            });
        }
        let good = riff(&[f, sample]);
        for limits in [
            Limits {
                max_file_bytes: -1,
                ..Limits::PLUGIN
            },
            Limits {
                max_channels: -1,
                ..Limits::PLUGIN
            },
            Limits {
                max_sample_rate: -1,
                ..Limits::PLUGIN
            },
            Limits {
                min_sample_rate: -1,
                ..Limits::PLUGIN
            },
            Limits {
                max_payload_bytes: -1,
                ..Limits::PLUGIN
            },
            Limits {
                max_payload_bytes: -100,
                ..Limits::PLUGIN
            },
            Limits {
                max_seconds: -1.,
                ..Limits::PLUGIN
            },
        ] {
            cases.push(Case {
                extension: "wav",
                data: good.clone(),
                limits,
            });
        }
    }
    for n in 0..12 {
        cases.push(Case {
            extension: "WAV",
            data: b"RIFF\0\0\0\0WAVE"[..n].to_vec(),
            limits: Limits::PLUGIN,
        });
    }
    for ext in [
        "",
        "wavX",
        "Wáv",
        "toolongextension",
        "mp3",
        "exe",
        "WAV",
        "WaV",
    ] {
        cases.push(Case {
            extension: ext,
            data: riff(&[fmt(1, 1, 8000, 16, None), chunk(b"data", &[0, 0])]),
            limits: Limits::PLUGIN,
        });
    }
    cases
}
pub fn extra_corpus() -> Vec<Case> {
    let limits = Limits::PLUGIN;
    let base = riff(&[fmt(1, 1, 8000, 16, None), chunk(b"data", &[0, 0])]);
    let mut cases = Vec::new();
    for offset in [4usize, 16, 40] {
        let mut data = base.clone();
        data[offset..offset + 4].copy_from_slice(&u32::MAX.to_le_bytes());
        cases.push(Case {
            extension: "wav",
            data,
            limits,
        });
    }
    for pad in [false, true] {
        let mut data = riff(&[
            fmt(1, 1, 8000, 16, None),
            chunk(b"data", &[0, 0]),
            chunk(b"LIST", &[42]),
        ]);
        if !pad {
            data.pop();
            let n = (data.len() - 8) as u32;
            data[4..8].copy_from_slice(&n.to_le_bytes());
        }
        cases.push(Case {
            extension: "wav",
            data,
            limits,
        });
    }
    let edges: [u64; 12] = [
        0,
        0x8000000000000000,
        1,
        0x8000000000000001,
        0x7fefffffffffffff,
        0xffefffffffffffff,
        0x0010000000000000,
        0x8010000000000000,
        0x7ff0000000000000,
        0xfff0000000000000,
        0x7ff8000000000000,
        0xfff8000000000000,
    ];
    let bytes: Vec<u8> = edges.iter().flat_map(|x| x.to_le_bytes()).collect();
    cases.push(Case {
        extension: "wav",
        data: riff(&[fmt(3, 1, 8000, 64, None), chunk(b"data", &bytes)]),
        limits,
    });
    cases
}
pub fn standard_file_cap_corpus() -> Vec<Case> {
    let base = riff(&[fmt(1, 1, 8000, 16, None), chunk(b"data", &[0, 0])]);
    let mut out = Vec::new();
    for length in [(32 << 20) - 1, 32 << 20, (32 << 20) + 1] {
        let mut data = base.clone();
        data.resize(length, 0);
        out.push(Case {
            extension: "wav",
            data,
            limits: Limits::STANDARD,
        });
    }
    out
}
