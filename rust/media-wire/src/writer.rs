use crate::{Command, Format, Kind};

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
        let mut out = Vec::with_capacity(large.saturating_add(64));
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
                    blob(&mut out, bytes)?;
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
                blob(&mut out, bytes)?;
            }
        }
        Some(out)
    }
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
