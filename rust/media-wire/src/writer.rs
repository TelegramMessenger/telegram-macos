use crate::{Command, Format, Kind, Pictures, Sounds};

impl Command<'_> {
    pub fn kind(&self) -> Kind {
        match self {
            Command::WarmUp => Kind::WarmUp,
            Command::Open { .. } => Kind::Open,
            Command::Read { .. } => Kind::Read,
            Command::Supply { .. } => Kind::Supply,
            Command::Seek { .. } => Kind::Seek,
            Command::Release { .. } => Kind::Release,
            Command::Close { .. } => Kind::Close,
            Command::FirstFrame { .. } => Kind::FirstFrame,
            Command::Timing { .. } => Kind::Timing,
            Command::Metadata { .. } => Kind::Metadata,
            Command::Artwork => Kind::Artwork,
            Command::Encode { .. } => Kind::Encode,
            Command::Write { .. } => Kind::Write,
            Command::Finish { .. } => Kind::Finish,
        }
    }

    pub fn data(&self) -> Option<Vec<u8>> {
        let large = match self {
            Command::Supply { bytes, .. } => bytes.map_or(0, <[u8]>::len),
            Command::Write { bytes, .. } => bytes.len(),
            Command::Read { released, .. }
            | Command::Seek { released, .. }
            | Command::Release { frames: released, .. } => std::mem::size_of_val(released.as_slice()),
            _ => 0,
        };
        self.write(large.saturating_add(64), |out, bytes| blob(out, bytes))
    }
}

impl<B> Command<'_, B> {
    fn write(&self, capacity: usize, write_bytes: impl FnOnce(&mut Vec<u8>, &B) -> Option<()>) -> Option<Vec<u8>> {
        let mut out = Vec::with_capacity(capacity);
        match self {
            Command::WarmUp | Command::Artwork => {}
            Command::Open { stream, size, audio, hardware, ignore_edit_list, edit_pixels } => {
                longs(&mut out, &[*stream, *size]);
                out.extend([*audio, *hardware].map(u8::from));
                out.push(u8::from(*ignore_edit_list) | (u8::from(*edit_pixels != 0) << 1));
                if *edit_pixels != 0 {
                    ints(&mut out, &[*edit_pixels]);
                }
            }
            Command::Read { stream, released: frames } | Command::Release { stream, frames } => {
                longs(&mut out, &[*stream]);
                list(&mut out, frames)?;
            }
            Command::Supply { stream, offset, bytes } => {
                longs(&mut out, &[*stream, *offset]);
                out.push(u8::from(bytes.is_some()));
                if let Some(bytes) = bytes {
                    write_bytes(&mut out, bytes)?;
                }
            }
            Command::Seek { stream, value, timescale, released } => {
                longs(&mut out, &[*stream, *value]);
                ints(&mut out, &[*timescale]);
                list(&mut out, released)?;
            }
            Command::Close { stream } | Command::Finish { stream } => longs(&mut out, &[*stream]),
            Command::FirstFrame { stream, size, width, height } => {
                longs(&mut out, &[*stream, *size]);
                ints(&mut out, &[*width, *height]);
            }
            Command::Timing { fragment } => out.push(u8::from(*fragment)),
            Command::Metadata { file_extension } => blob(&mut out, file_extension.as_bytes())?,
            Command::Encode { stream, format } => {
                longs(&mut out, &[*stream]);
                write_format(&mut out, format);
            }
            Command::Write { stream, time, bytes } => {
                longs(&mut out, &[*stream, *time]);
                write_bytes(&mut out, bytes)?;
            }
        }
        Some(out)
    }
}

pub fn write_header(fields: &[i64]) -> Option<Vec<u8>> {
    let (&tag, args) = fields.split_first()?;
    let kind = Kind::new(u32::try_from(tag).ok()?)?;
    let flag = |n: i64| match n {
        0 => Some(false),
        1 => Some(true),
        _ => None,
    };
    let int = |n: i64| i32::try_from(n).ok();
    let size = |n: i64| usize::try_from(n).ok();
    let command: Command<'_, usize> = match (kind, args) {
        (Kind::Open, &[stream, size, audio, hardware, ignore, pixels]) => Command::Open {
            stream, size, audio: flag(audio)?, hardware: flag(hardware)?, ignore_edit_list: flag(ignore)?, edit_pixels: int(pixels)?,
        },
        (Kind::Read, &[stream, ref frames @ ..]) => Command::Read { stream, released: frames.to_vec() },
        (Kind::Release, &[stream, ref frames @ ..]) => Command::Release { stream, frames: frames.to_vec() },
        (Kind::Supply, &[stream, offset, count]) => Command::Supply {
            stream, offset, bytes: if count == -1 { None } else { Some(size(count)?) },
        },
        (Kind::Seek, &[stream, value, scale, ref frames @ ..]) => Command::Seek {
            stream, value, timescale: int(scale)?, released: frames.to_vec(),
        },
        (Kind::FirstFrame, &[stream, size, w, h]) => Command::FirstFrame { stream, size, width: int(w)?, height: int(h)? },
        (Kind::Encode, &[stream, 1, w, h, fps, interval, scale, rate, bt601, full]) => Command::Encode {
            stream,
            format: Format::Pictures(Pictures {
                width: int(w)?, height: int(h)?, thousandths_of_frame_rate: int(fps)?, key_frame_interval: int(interval)?,
                timescale: int(scale)?, bit_rate: int(rate)?, is_bt601: flag(bt601)?, is_full_range: flag(full)?,
            }),
        },
        (Kind::Encode, &[stream, 0, hz, input, rate, channels, bit_rate]) => Command::Encode {
            stream,
            format: Format::Sounds(Sounds {
                input_rate: int(hz)?, input_channels: int(input)?, rate: int(rate)?, channels: int(channels)?, bit_rate: int(bit_rate)?,
            }),
        },
        (Kind::Write, &[stream, time, count]) => Command::Write { stream, time, bytes: size(count)? },
        _ => return None,
    };
    command.write(fields.len() * 8, |out, &count| length(out, count))
}

fn write_format(out: &mut Vec<u8>, format: &Format) {
    match format {
        Format::Pictures(p) => {
            out.push(1);
            ints(out, &[p.width, p.height, p.thousandths_of_frame_rate, p.key_frame_interval, p.timescale, p.bit_rate]);
            out.extend([p.is_bt601, p.is_full_range].map(u8::from));
        }
        Format::Sounds(s) => {
            out.push(0);
            ints(out, &[s.input_rate, s.input_channels, s.rate, s.channels, s.bit_rate]);
        }
    }
}

fn longs(out: &mut Vec<u8>, values: &[i64]) {
    for value in values {
        out.extend_from_slice(&value.to_be_bytes());
    }
}

fn ints(out: &mut Vec<u8>, values: &[i32]) {
    for value in values {
        out.extend_from_slice(&value.to_be_bytes());
    }
}

fn length(out: &mut Vec<u8>, count: usize) -> Option<()> {
    out.extend_from_slice(&u32::try_from(count).ok()?.to_be_bytes());
    Some(())
}

fn list(out: &mut Vec<u8>, values: &[i64]) -> Option<()> {
    length(out, values.len())?;
    longs(out, values);
    Some(())
}

fn blob(out: &mut Vec<u8>, bytes: &[u8]) -> Option<()> {
    length(out, bytes.len())?;
    out.extend_from_slice(bytes);
    Some(())
}
