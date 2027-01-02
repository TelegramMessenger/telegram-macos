use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::sync::{Mutex, PoisonError};
use telegram_frame_source::{
    Action, ChargeKind, ColorValue, Descriptor, FailureReason, FrameCache, FrameSource,
    RenderPolicy, Reply, SourceKind, StepOutput, error_outcome, mirror_rows_bgra,
};

struct WireReader<'a>(&'a [u8]);

impl<'a> WireReader<'a> {
    fn take(&mut self, count: usize) -> Option<&'a [u8]> {
        let (head, rest) = self.0.split_at_checked(count)?;
        self.0 = rest;
        Some(head)
    }

    fn u8(&mut self) -> Option<u8> {
        Some(self.take(1)?[0])
    }

    fn u32(&mut self) -> Option<u32> {
        Some(u32::from_be_bytes(self.take(4)?.try_into().ok()?))
    }

    fn i32(&mut self) -> Option<i32> {
        Some(i32::from_be_bytes(self.take(4)?.try_into().ok()?))
    }

    fn u64(&mut self) -> Option<u64> {
        Some(u64::from_be_bytes(self.take(8)?.try_into().ok()?))
    }

    fn i64(&mut self) -> Option<i64> {
        Some(i64::from_be_bytes(self.take(8)?.try_into().ok()?))
    }

    fn f64(&mut self) -> Option<f64> {
        Some(f64::from_be_bytes(self.take(8)?.try_into().ok()?))
    }

    fn string(&mut self) -> Option<String> {
        let len = usize::try_from(self.u32()?).ok()?;
        let bytes = self.take(len)?;
        std::str::from_utf8(bytes).ok().map(str::to_owned)
    }

    fn descriptor(&mut self) -> Option<Descriptor> {
        let kind = SourceKind::from_raw(self.u8()?)?;
        let flags = self.u8()?;
        let fitz = self.i32()?;
        let rgb = [self.f64()?, self.f64()?, self.f64()?];
        let content_id = self.string()?;
        let color_count = usize::try_from(self.u32()?).ok()?;
        let mut key_path_colors = Vec::with_capacity(color_count.min(256));
        for _ in 0..color_count {
            let key_path = self.string()?;
            let red = self.f64()?;
            let green = self.f64()?;
            let blue = self.f64()?;
            key_path_colors.push(ColorValue { key_path, red, green, blue });
        }
        Some(Descriptor {
            kind,
            content_id,
            tintable: flags & 1 != 0,
            mirror: flags & 2 != 0,
            fitz_modifier: (flags & 4 != 0).then_some(fitz),
            color: (flags & 8 != 0).then_some(rgb),
            key_path_colors,
        })
    }

    fn finish(&self) -> Option<()> {
        self.0.is_empty().then_some(())
    }
}

fn put_u32(out: &mut Vec<u8>, value: u32) {
    out.extend_from_slice(&value.to_be_bytes());
}

fn put_i32(out: &mut Vec<u8>, value: i32) {
    out.extend_from_slice(&value.to_be_bytes());
}

fn put_u64(out: &mut Vec<u8>, value: u64) {
    out.extend_from_slice(&value.to_be_bytes());
}

fn put_i64(out: &mut Vec<u8>, value: i64) {
    out.extend_from_slice(&value.to_be_bytes());
}

fn put_f64(out: &mut Vec<u8>, value: f64) {
    out.extend_from_slice(&value.to_bits().to_be_bytes());
}

fn put_string(out: &mut Vec<u8>, value: &str) {
    put_u32(out, value.len() as u32);
    out.extend_from_slice(value.as_bytes());
}

fn encode_step(source: &FrameSource, output: StepOutput) -> Vec<u8> {
    let mut out = Vec::new();
    put_u32(&mut out, output.actions.len() as u32);
    for action in output.actions {
        match action {
            Action::LoadBytes { key, generation } => {
                out.push(1);
                put_string(&mut out, &key);
                put_u64(&mut out, generation);
            }
            Action::CancelBytes { key, generation } => {
                out.push(2);
                put_string(&mut out, &key);
                put_u64(&mut out, generation);
            }
            Action::HelperOpen { key, generation } => {
                out.push(3);
                put_string(&mut out, &key);
                put_u64(&mut out, generation);
                let desc = source.descriptor(&key);
                let fitz = desc.and_then(|d| d.fitz_modifier);
                let color = desc.and_then(|d| d.color);
                let flags = u8::from(fitz.is_some()) | (u8::from(color.is_some()) << 1);
                out.push(flags);
                put_i32(&mut out, fitz.unwrap_or(0));
                for channel in color.unwrap_or([0.0; 3]) {
                    put_f64(&mut out, channel);
                }
                let kind = source.effective_kind(&key).unwrap_or(SourceKind::Lottie);
                out.push(kind as u8);
            }
            Action::CancelOpen { key, generation } => {
                out.push(4);
                put_string(&mut out, &key);
                put_u64(&mut out, generation);
            }
            Action::HelperRender { request, key, generation, handle, batch } => {
                out.push(5);
                put_u64(&mut out, request);
                put_string(&mut out, &key);
                put_u64(&mut out, generation);
                put_i64(&mut out, handle);
                put_i32(&mut out, batch.frame);
                put_i32(&mut out, batch.count);
                put_i32(&mut out, batch.step);
                put_i32(&mut out, batch.width);
                put_i32(&mut out, batch.height);
                put_i32(&mut out, batch.bytes_per_row);
                let colors = source.descriptor(&key).map_or(&[][..], |d| &d.key_path_colors);
                put_u32(&mut out, colors.len() as u32);
                for entry in colors {
                    put_string(&mut out, &entry.key_path);
                    put_f64(&mut out, entry.red);
                    put_f64(&mut out, entry.green);
                    put_f64(&mut out, entry.blue);
                }
            }
            Action::CancelRender { request } => {
                out.push(6);
                put_u64(&mut out, request);
            }
            Action::HelperClose { handle } => {
                out.push(7);
                put_i64(&mut out, handle);
            }
            Action::ResolveName { key, generation, prefix, name } => {
                out.push(8);
                put_string(&mut out, &key);
                put_u64(&mut out, generation);
                put_string(&mut out, &prefix);
                put_string(&mut out, &name);
            }
            Action::DropBytes { key } => {
                out.push(9);
                put_string(&mut out, &key);
            }
            Action::CleanLoop { key, since_bits } => {
                out.push(10);
                put_string(&mut out, &key);
                put_u64(&mut out, since_bits);
            }
            Action::RetryOpen { key, generation, delay_ms } => {
                out.push(11);
                put_string(&mut out, &key);
                put_u64(&mut out, generation);
                put_u32(&mut out, delay_ms);
            }
            Action::CancelRetry { key, generation } => {
                out.push(12);
                put_string(&mut out, &key);
                put_u64(&mut out, generation);
            }
        }
    }
    put_u32(&mut out, output.replies.len() as u32);
    for reply in output.replies {
        match reply {
            Reply::OpenReady { key, info } => {
                out.push(1);
                put_string(&mut out, &key);
                put_u32(&mut out, info.width);
                put_u32(&mut out, info.height);
                out.push(u8::from(info.frames.is_some()));
                put_u64(&mut out, info.frames.unwrap_or(0) as u64);
                put_u32(&mut out, info.rate);
                out.push(u8::from(info.tintable));
            }
            Reply::OpenFailed { key, reason } => {
                out.push(2);
                put_string(&mut out, &key);
                out.push(reason as u8);
            }
            Reply::FramesReady { request, row_bytes, mirror, width, height, count, is_last } => {
                out.push(3);
                put_u64(&mut out, request);
                put_u64(&mut out, row_bytes as u64);
                out.push(u8::from(mirror));
                put_u32(&mut out, width);
                put_u32(&mut out, height);
                put_u64(&mut out, count as u64);
                out.push(u8::from(is_last));
            }
            Reply::FramesFailed { request, reason } => {
                out.push(4);
                put_u64(&mut out, request);
                out.push(reason as u8);
            }
        }
    }
    out
}

pub(crate) fn open(_id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || {
        let source = if input.is_empty() {
            FrameSource::default()
        } else if input.len() == 4 {
            let max_in_flight = usize::try_from(u32::from_be_bytes(input.try_into().ok()?)).ok()?;
            FrameSource::with_max_in_flight(max_in_flight)
        } else if input.len() == 8 {
            let max_in_flight = usize::try_from(u32::from_be_bytes(input[..4].try_into().ok()?)).ok()?;
            let cache_bytes = usize::try_from(u32::from_be_bytes(input[4..8].try_into().ok()?)).ok()?;
            FrameSource::with_limits(max_in_flight, cache_bytes)
        } else {
            return None;
        };
        Some(Mutex::new(source))
    })
}

fn dispatch(source: &mut FrameSource, input: &[u8]) -> Option<Vec<u8>> {
    let mut reader = WireReader(input);
    let op = reader.u8()?;
    match op {
        1 => {
            let descriptor = reader.descriptor()?;
            reader.finish()?;
            let key = source.register(descriptor)?;
            let mut out = Vec::with_capacity(4 + key.len());
            put_string(&mut out, &key);
            Some(out)
        }
        2 => {
            let key = reader.string()?;
            reader.finish()?;
            let step = source.open(&key);
            Some(encode_step(source, step))
        }
        3 => {
            let key = reader.string()?;
            let generation = reader.u64()?;
            let byte_len = usize::try_from(reader.u64()?).ok()?;
            let tintable = match reader.u8()? {
                0 => None,
                1 => Some(false),
                2 => Some(true),
                _ => return None,
            };
            let step = if reader.0.is_empty() {
                source.bytes_loaded(&key, generation, byte_len, tintable)
            } else {
                let loaded_kind = match reader.u8()? {
                    0 => None,
                    raw => Some(SourceKind::from_raw(raw - 1)?),
                };
                reader.finish()?;
                source.bytes_loaded_with_kind(&key, generation, byte_len, tintable, loaded_kind, &[])
            };
            Some(encode_step(source, step))
        }
        4 => {
            let key = reader.string()?;
            let generation = reader.u64()?;
            reader.finish()?;
            let step = source.bytes_failed(&key, generation);
            Some(encode_step(source, step))
        }
        5 => {
            let key = reader.string()?;
            let generation = reader.u64()?;
            let handle = reader.i64()?;
            let width = reader.i32()?;
            let height = reader.i32()?;
            let start = reader.i32()?;
            let end = reader.i32()?;
            let fps = reader.i32()?;
            let step = if reader.0.is_empty() {
                source.helper_opened(&key, generation, handle, width, height, start, end, fps)
            } else {
                let has_end = reader.u8()? != 0;
                reader.finish()?;
                source.helper_opened_media(&key, generation, handle, width, height, start, has_end.then_some(end), fps)
            };
            Some(encode_step(source, step))
        }
        6 => {
            let key = reader.string()?;
            let generation = reader.u64()?;
            let reason = FailureReason::from_raw(reader.u8()?)?;
            let retryable = reader.u8()? != 0;
            reader.finish()?;
            let step = source.helper_open_failed(&key, generation, reason, retryable);
            Some(encode_step(source, step))
        }
        7 => {
            let request = reader.u64()?;
            let key = reader.string()?;
            let first = usize::try_from(reader.u64()?).ok()?;
            let count = usize::try_from(reader.u64()?).ok()?;
            let step_by = usize::try_from(reader.u64()?).ok()?;
            let width = reader.u32()?;
            let height = reader.u32()?;
            reader.finish()?;
            let step = source.frames(request, &key, first, count, step_by, width, height);
            Some(encode_step(source, step))
        }
        8 => {
            let request = reader.u64()?;
            let row_bytes = usize::try_from(reader.u64()?).ok()?;
            let byte_len = usize::try_from(reader.u64()?).ok()?;
            let step = if reader.0.is_empty() {
                source.helper_frames_ok(request, row_bytes, byte_len)
            } else if reader.0.len() == 9 {
                let now = reader.f64()?;
                let slow = reader.u8()? != 0;
                reader.finish()?;
                source.helper_frames_ok_timed(request, row_bytes, byte_len, now, slow)
            } else {
                let delivered = usize::try_from(reader.u32()?).ok()?;
                let has_discovered = reader.u8()? != 0;
                let discovered_raw = usize::try_from(reader.u64()?).ok()?;
                let eof = reader.u8()? != 0;
                reader.finish()?;
                source.helper_frames_ok_media(
                    request,
                    row_bytes,
                    byte_len,
                    delivered,
                    has_discovered.then_some(discovered_raw),
                    eof,
                )
            };
            Some(encode_step(source, step))
        }
        9 => {
            let request = reader.u64()?;
            let reason = FailureReason::from_raw(reader.u8()?)?;
            let retryable = reader.u8()? != 0;
            let drop_handle = reader.u8()? != 0;
            reader.finish()?;
            let step = source.helper_frames_failed(request, reason, retryable, drop_handle);
            Some(encode_step(source, step))
        }
        10 => {
            let count = usize::try_from(reader.u32()?).ok()?;
            let mut handles = Vec::with_capacity(count.min(256));
            for _ in 0..count {
                handles.push(reader.i64()?);
            }
            reader.finish()?;
            source.invalidate_handles(&handles);
            Some(encode_step(source, StepOutput::default()))
        }
        11 => {
            let key = reader.string()?;
            reader.finish()?;
            let step = source.close(&key);
            Some(encode_step(source, step))
        }
        12 => {
            let key = reader.string()?;
            reader.finish()?;
            let step = source.unregister(&key);
            Some(encode_step(source, step))
        }
        13 => {
            let key = reader.string()?;
            let generation = reader.u64()?;
            let descriptor = reader.descriptor()?;
            reader.finish()?;
            let step = source.resolved(&key, generation, descriptor);
            Some(encode_step(source, step))
        }
        14 => {
            let key = reader.string()?;
            let generation = reader.u64()?;
            let reason = FailureReason::from_raw(reader.u8()?)?;
            reader.finish()?;
            let step = source.resolve_failed(&key, generation, reason);
            Some(encode_step(source, step))
        }
        15 => {
            let request = reader.u64()?;
            let key = reader.string()?;
            let first = usize::try_from(reader.u64()?).ok()?;
            let count = usize::try_from(reader.u64()?).ok()?;
            let step_by = usize::try_from(reader.u64()?).ok()?;
            let width = reader.u32()?;
            let height = reader.u32()?;
            reader.finish()?;
            let step = source.frames_with_mode(request, &key, first, count, step_by, width, height, true);
            Some(encode_step(source, step))
        }
        16 => {
            let [code, open @ (0 | 1), live @ (0 | 1), terminal @ (0 | 1)] = reader.0 else {
                return None;
            };
            let (reason, retryable, drop) = error_outcome(*code, *open == 1, *live == 1, *terminal == 1)?;
            Some(vec![reason as u8, u8::from(retryable), u8::from(drop)])
        }
        18 => {
            let key = reader.string()?;
            reader.finish()?;
            let step = source.park(&key);
            Some(encode_step(source, step))
        }
        19 => {
            let key = reader.string()?;
            let generation = reader.u64()?;
            reader.finish()?;
            let step = source.retry_ready(&key, generation);
            Some(encode_step(source, step))
        }
        20 => {
            let key = reader.string()?;
            reader.finish()?;
            let step = source.park_idle(&key);
            Some(encode_step(source, step))
        }
        _ => None,
    }
}

pub(crate) fn step(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let state = find::<Mutex<FrameSource>>(id)?;
        let mut guard = state.lock().unwrap_or_else(PoisonError::into_inner);
        dispatch(&mut guard, input)
    })
}

pub(crate) fn cache_read(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let mut reader = WireReader(input);
    let (Some(key), Some(first), Some(count), Some(step_by), Some(width), Some(height)) = (
        reader.string(),
        reader.u64().and_then(|v| usize::try_from(v).ok()),
        reader.u64().and_then(|v| usize::try_from(v).ok()),
        reader.u64().and_then(|v| usize::try_from(v).ok()),
        reader.u32(),
        reader.u32(),
    ) else {
        return false;
    };
    if reader.finish().is_none() {
        return false;
    }
    let Some(state) = find::<Mutex<FrameSource>>(id) else {
        return false;
    };
    let plan = {
        let mut guard = state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.cache_lookup(&key, first, count, step_by, width, height)
    };
    let Some(plan) = plan else {
        return false;
    };
    let Some(total) = plan.frame_bytes.checked_mul(plan.encoded.len()) else {
        return false;
    };
    if output.len() == total {
        FrameCache::decode_batch_into(&plan.encoded, plan.frame_bytes, output)
    } else if output.len() == total + 1 {
        if !FrameCache::decode_batch_into(&plan.encoded, plan.frame_bytes, &mut output[..total]) {
            return false;
        }
        output[total] = u8::from(plan.is_last);
        true
    } else {
        false
    }
}

pub(crate) fn cache_store(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let mut reader = WireReader(input);
    let (Some(key), Some(first), Some(count), Some(step_by), Some(width), Some(height), Some(already_mirrored)) = (
        reader.string(),
        reader.u64().and_then(|v| usize::try_from(v).ok()),
        reader.u64().and_then(|v| usize::try_from(v).ok()),
        reader.u64().and_then(|v| usize::try_from(v).ok()),
        reader.u32(),
        reader.u32(),
        reader.u8(),
    ) else {
        return false;
    };
    let raw = reader.0;
    let Some(state) = find::<Mutex<FrameSource>>(id) else {
        return false;
    };
    let plan = {
        let guard = state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.cache_store_plan(&key, first, count, step_by, width, height, raw.len())
    };
    let Some(plan) = plan else {
        return false;
    };
    let need_mirror = plan.mirror && already_mirrored == 0;
    let encoded = if need_mirror {
        if output.len() != raw.len() && output.len() != raw.len() + 1 {
            return false;
        }
        output[..raw.len()].copy_from_slice(raw);
        if !mirror_rows_bgra(&mut output[..raw.len()], width as usize, height as usize, plan.row_bytes, count) {
            return false;
        }
        if output.len() == raw.len() + 1 {
            output[raw.len()] = u8::from(plan.is_last);
        }
        if !plan.can_store {
            return true;
        }
        let Some(encoded) = FrameCache::encode_batch(count, plan.frame_bytes, &output[..raw.len()]) else {
            return false;
        };
        encoded
    } else {
        if output.len() == 1 {
            output[0] = u8::from(plan.is_last);
        } else if !output.is_empty() {
            return false;
        }
        if !plan.can_store {
            return true;
        }
        let Some(encoded) = FrameCache::encode_batch(count, plan.frame_bytes, raw) else {
            return false;
        };
        encoded
    };
    let mut guard = state.lock().unwrap_or_else(PoisonError::into_inner);
    guard.cache_commit(&key, width, height, plan.frame, plan.step, plan.frame_bytes, encoded);
    true
}

pub(crate) fn policy_open(_id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || input.is_empty().then(|| Mutex::new(RenderPolicy::default())))
}

fn encode_policy_message(message: Option<String>) -> Vec<u8> {
    let mut out = Vec::new();
    match message {
        Some(text) => {
            out.push(1);
            put_string(&mut out, &text);
        }
        None => out.push(0),
    }
    out
}

fn dispatch_policy(policy: &mut RenderPolicy, input: &[u8]) -> Option<Vec<u8>> {
    let mut reader = WireReader(input);
    let op = reader.u8()?;
    match op {
        2 => {
            let key = reader.i64()?;
            let now = reader.f64()?;
            reader.finish()?;
            Some(i64::from(policy.failure_count(key, now)).to_be_bytes().to_vec())
        }
        3 => {
            let key = reader.i64()?;
            let now = reader.f64()?;
            reader.finish()?;
            Some(i64::from(policy.suspicion_count(key, now)).to_be_bytes().to_vec())
        }
        4 => {
            let key = reader.i64()?;
            reader.finish()?;
            Some(i64::from(policy.has_terminal_failure(key)).to_be_bytes().to_vec())
        }
        5 => {
            let key = reader.i64()?;
            let now = reader.f64()?;
            reader.finish()?;
            Some(i64::from(policy.is_poisoned(key, now)).to_be_bytes().to_vec())
        }
        6 => {
            let kind = ChargeKind::from_raw(reader.u8()?)?;
            let key = reader.i64()?;
            let crash = reader.i64()?;
            let now = reader.f64()?;
            let activity = reader.string()?;
            reader.finish()?;
            Some(encode_policy_message(policy.charge(kind, key, crash, &activity, now)))
        }
        7 => {
            let key = reader.i64()?;
            let reason = reader.string()?;
            reader.finish()?;
            Some(encode_policy_message(Some(policy.record_culprit(key, &reason))))
        }
        8 => {
            let key = reader.i64()?;
            let has_crash = reader.u8()? != 0;
            let crash = reader.i64()?;
            let now = reader.f64()?;
            let reason = reader.string()?;
            reader.finish()?;
            let msg = policy.record_suspicion(key, &reason, has_crash.then_some(crash), now);
            Some(encode_policy_message(Some(msg)))
        }
        9 => {
            let key = reader.i64()?;
            let has_crash = reader.u8()? != 0;
            let crash = reader.i64()?;
            let now = reader.f64()?;
            let reason = reader.string()?;
            reader.finish()?;
            let msg = policy.record_failure(key, &reason, has_crash.then_some(crash), now);
            Some(encode_policy_message(Some(msg)))
        }
        10 => {
            let key = reader.i64()?;
            let duration = reader.f64()?;
            let frames = reader.i32()?;
            let now = reader.f64()?;
            reader.finish()?;
            Some(encode_policy_message(policy.record_slow_render(key, duration, frames, now)))
        }
        11 => {
            let key = reader.i64()?;
            let since = reader.f64()?;
            let now = reader.f64()?;
            reader.finish()?;
            policy.record_clean_loop(key, since, now);
            Some(vec![0])
        }
        _ => None,
    }
}

pub(crate) fn policy_step(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let state = find::<Mutex<RenderPolicy>>(id)?;
        let mut guard = state.lock().unwrap_or_else(PoisonError::into_inner);
        dispatch_policy(&mut guard, input)
    })
}

pub(crate) fn kind(_id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let [result] = output else { return false };
    let Some(kind) = telegram_frame_source::detect_media_kind(input) else {
        return false;
    };
    *result = kind as u8;
    true
}

pub(crate) fn mirror(_id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let mut reader = WireReader(input);
    let (Some(width), Some(height), Some(row_bytes), Some(count)) =
        (reader.u32(), reader.u32(), reader.u32(), reader.u32())
    else {
        return false;
    };
    let pixels = reader.0;
    if pixels.len() != output.len() {
        return false;
    }
    output.copy_from_slice(pixels);
    mirror_rows_bgra(
        output,
        width as usize,
        height as usize,
        row_bytes as usize,
        count as usize,
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use telegram_frame_source::OpenInfo;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        (answer.state == 0).then_some(answer.id)
    }

    fn run(handle: u64, payload: &[u8]) -> Option<Vec<u8>> {
        let out_id = id(step(handle, payload))?;
        Some(find::<Vec<u8>>(out_id)?.to_vec())
    }

    #[test]
    fn register_open_render_resolve_and_mirror_through_border() {
        let handle = id(open(0, &[])).unwrap();
        let mut reg = vec![1u8, 0, 1 | 2 | 4 | 8];
        put_i32(&mut reg, 2);
        for c in [0.1, 0.2, 0.3] {
            put_f64(&mut reg, c);
        }
        put_string(&mut reg, "emoji/1");
        put_u32(&mut reg, 1);
        put_string(&mut reg, "a.**");
        for c in [0.4, 0.5, 0.6] {
            put_f64(&mut reg, c);
        }
        let reg_out = run(handle, &reg).unwrap();
        let mut r = WireReader(&reg_out);
        let key = r.string().unwrap();
        assert!(key.starts_with("fs_"));
        assert!(!key.contains(':'));

        let mut open_req = vec![2u8];
        put_string(&mut open_req, &key);
        let open_out = run(handle, &open_req).unwrap();
        let mut r = WireReader(&open_out);
        assert_eq!(r.u32(), Some(1));
        assert_eq!(r.u8(), Some(1));
        assert_eq!(r.string().as_deref(), Some(key.as_str()));
        assert_eq!(r.u64(), Some(1));
        assert_eq!(r.u32(), Some(0));

        let mut loaded = vec![3u8];
        put_string(&mut loaded, &key);
        put_u64(&mut loaded, 1);
        put_u64(&mut loaded, 128);
        loaded.push(2);
        let loaded_out = run(handle, &loaded).unwrap();
        let mut r = WireReader(&loaded_out);
        assert_eq!(r.u32(), Some(1));
        assert_eq!(r.u8(), Some(3));
        assert_eq!(r.string().as_deref(), Some(key.as_str()));
        assert_eq!(r.u64(), Some(1));
        assert_eq!(r.u8(), Some(3));
        assert_eq!(r.i32(), Some(2));
        assert_eq!(r.f64(), Some(0.1));
        assert_eq!(r.f64(), Some(0.2));
        assert_eq!(r.f64(), Some(0.3));

        let mut named = vec![2u8];
        put_string(&mut named, "app.duck[Fill 1=0079FF]");
        let named_out = run(handle, &named).unwrap();
        let mut r = WireReader(&named_out);
        assert_eq!(r.u32(), Some(1));
        assert_eq!(r.u8(), Some(8));
        assert_eq!(r.string().as_deref(), Some("app.duck[Fill 1=0079FF]"));
        assert_eq!(r.u64(), Some(2));
        assert_eq!(r.string().as_deref(), Some("app"));
        assert_eq!(r.string().as_deref(), Some("duck"));

        let mut mirror_in = Vec::new();
        for v in [2u32, 1, 8, 1] {
            put_u32(&mut mirror_in, v);
        }
        mirror_in.extend_from_slice(&[1, 2, 3, 4, 5, 6, 7, 8]);
        let mut mirrored = [0u8; 8];
        assert!(mirror(0, &mirror_in, &mut mirrored));
        assert_eq!(mirrored, [5, 6, 7, 8, 1, 2, 3, 4]);
        assert!(!mirror(0, &mirror_in[..4], &mut mirrored));
    }

    #[test]
    fn encodes_known_and_unknown_frame_counts_and_is_last() {
        let source = FrameSource::default();
        let bytes = encode_step(
            &source,
            StepOutput {
                actions: Vec::new(),
                replies: vec![
                    Reply::OpenReady {
                        key: "known".into(),
                        info: OpenInfo { width: 64, height: 64, frames: Some(30), rate: 30, tintable: true },
                    },
                    Reply::OpenReady {
                        key: "stream".into(),
                        info: OpenInfo { width: 128, height: 128, frames: None, rate: 60, tintable: false },
                    },
                    Reply::FramesReady {
                        request: 1,
                        row_bytes: 256,
                        mirror: false,
                        width: 64,
                        height: 64,
                        count: 1,
                        is_last: false,
                    },
                    Reply::FramesReady {
                        request: 2,
                        row_bytes: 256,
                        mirror: true,
                        width: 64,
                        height: 64,
                        count: 1,
                        is_last: true,
                    },
                ],
            },
        );
        let mut r = WireReader(&bytes);
        assert_eq!(r.u32(), Some(0));
        assert_eq!(r.u32(), Some(4));

        assert_eq!(r.u8(), Some(1));
        assert_eq!(r.string().as_deref(), Some("known"));
        assert_eq!((r.u32(), r.u32(), r.u8(), r.u64(), r.u32(), r.u8()), (Some(64), Some(64), Some(1), Some(30), Some(30), Some(1)));

        assert_eq!(r.u8(), Some(1));
        assert_eq!(r.string().as_deref(), Some("stream"));
        assert_eq!((r.u32(), r.u32(), r.u8(), r.u64(), r.u32(), r.u8()), (Some(128), Some(128), Some(0), Some(0), Some(60), Some(0)));

        assert_eq!(r.u8(), Some(3));
        assert_eq!((r.u64(), r.u64(), r.u8(), r.u32(), r.u32(), r.u64(), r.u8()), (Some(1), Some(256), Some(0), Some(64), Some(64), Some(1), Some(0)));

        assert_eq!(r.u8(), Some(3));
        assert_eq!((r.u64(), r.u64(), r.u8(), r.u32(), r.u32(), r.u64(), r.u8()), (Some(2), Some(256), Some(1), Some(64), Some(64), Some(1), Some(1)));
        assert!(r.finish().is_some());
    }

    #[test]
    fn malformed_border_inputs_are_refused() {
        let handle = id(open(0, &[])).unwrap();
        assert!(run(handle, &[]).is_none());
        assert!(run(handle, &[99]).is_none());
        assert!(run(handle, &[2, 0, 0, 0, 5, b'a']).is_none());
        assert!(run(0, &[2, 0, 0, 0, 0]).is_none());
        assert_eq!(run(handle, &[16, 1, 1, 1, 0]), Some(vec![4, 1, 1]));
        for input in [&[16, 1, 1, 1][..], &[16, 1, 1, 1, 0, 0], &[16, 7, 0, 1, 0], &[16, 1, 2, 1, 0], &[16, 1, 1, 1, 2]] {
            assert!(run(handle, input).is_none(), "{input:?}");
        }
    }

    #[test]
    fn render_policy_steps_through_border() {
        let handle = id(policy_open(0, &[])).unwrap();
        let call = |payload: &[u8]| -> Vec<u8> {
            let out_id = id(policy_step(handle, payload)).unwrap();
            find::<Vec<u8>>(out_id).unwrap().to_vec()
        };
        let mut fail = vec![9u8];
        put_i64(&mut fail, 7);
        fail.push(0);
        put_i64(&mut fail, 0);
        put_f64(&mut fail, 100.0);
        put_string(&mut fail, "bad");
        for _ in 0..3 {
            let reply = call(&fail);
            assert_eq!(reply[0], 1);
        }
        let mut check = vec![5u8];
        put_i64(&mut check, 7);
        put_f64(&mut check, 105.0);
        assert_eq!(i64::from_be_bytes(call(&check).try_into().unwrap()), 1);

        let mut clean = vec![11u8];
        put_i64(&mut clean, 7);
        put_f64(&mut clean, 120.0);
        put_f64(&mut clean, 125.0);
        assert_eq!(call(&clean), vec![0]);
        let mut count = vec![2u8];
        put_i64(&mut count, 7);
        put_f64(&mut count, 125.0);
        assert_eq!(i64::from_be_bytes(call(&count).try_into().unwrap()), 0);
    }

    #[test]
    fn cache_and_park_step_through_border() {
        let handle = id(open(0, &[])).unwrap();
        let mut reg = vec![1u8, 0, 0];
        put_i32(&mut reg, 0);
        for _ in 0..3 {
            put_f64(&mut reg, 0.0);
        }
        put_string(&mut reg, "emoji/border");
        put_u32(&mut reg, 0);
        let reg_out = run(handle, &reg).unwrap();
        let key = WireReader(&reg_out).string().unwrap();

        let mut open_req = vec![2u8];
        put_string(&mut open_req, &key);
        run(handle, &open_req).unwrap();
        let mut loaded = vec![3u8];
        put_string(&mut loaded, &key);
        put_u64(&mut loaded, 1);
        put_u64(&mut loaded, 64);
        loaded.push(0);
        run(handle, &loaded).unwrap();
        let mut opened = vec![5u8];
        put_string(&mut opened, &key);
        put_u64(&mut opened, 1);
        put_i64(&mut opened, 99);
        for v in [64i32, 64, 0, 2, 30] {
            put_i32(&mut opened, v);
        }
        run(handle, &opened).unwrap();

        let mut get = Vec::new();
        put_string(&mut get, &key);
        for v in [0u64, 2, 1] {
            put_u64(&mut get, v);
        }
        for v in [2u32, 2] {
            put_u32(&mut get, v);
        }
        let mut out_buf = vec![0u8; 33];
        assert!(!cache_read(handle, &get, &mut out_buf));

        let raw = vec![9u8; 32];
        let mut put = get.clone();
        put.push(0);
        put.extend_from_slice(&raw);
        let mut flag = [0u8; 1];
        assert!(cache_store(handle, &put, &mut flag));
        assert_eq!(flag[0], 1);

        assert!(cache_read(handle, &get, &mut out_buf));
        assert_eq!(&out_buf[..32], raw.as_slice());
        assert_eq!(out_buf[32], 1);

        let mut exact = vec![0u8; 32];
        assert!(cache_read(handle, &get, &mut exact));
        assert_eq!(exact, raw);

        let mut park = vec![18u8];
        put_string(&mut park, &key);
        let park_out = run(handle, &park).unwrap();
        let mut r = WireReader(&park_out);
        assert_eq!(r.u32(), Some(1));
        assert_eq!(r.u8(), Some(7));
        assert_eq!(r.i64(), Some(99));
    }

    #[test]
    fn video_still_auto_and_retry_step_through_border() {
        let handle = id(open(0, &[])).unwrap();
        let mut reg = vec![1u8, 3, 0];
        put_i32(&mut reg, 0);
        for _ in 0..3 {
            put_f64(&mut reg, 0.0);
        }
        put_string(&mut reg, "emoji/unknown");
        put_u32(&mut reg, 0);
        let reg_out = run(handle, &reg).unwrap();
        let key = WireReader(&reg_out).string().unwrap();

        let mut open_req = vec![2u8];
        put_string(&mut open_req, &key);
        let open_out = run(handle, &open_req).unwrap();
        let mut r = WireReader(&open_out);
        assert_eq!(r.u32(), Some(1));
        assert_eq!(r.u8(), Some(1));

        let mut load_fail = vec![4u8];
        put_string(&mut load_fail, &key);
        put_u64(&mut load_fail, 1);
        let retry_out = run(handle, &load_fail).unwrap();
        let mut r = WireReader(&retry_out);
        assert_eq!(r.u32(), Some(1));
        assert_eq!(r.u8(), Some(11));
        assert_eq!(r.string().as_deref(), Some(key.as_str()));
        assert_eq!(r.u64(), Some(1));
        assert_eq!(r.u32(), Some(200));

        let mut retry = vec![19u8];
        put_string(&mut retry, &key);
        put_u64(&mut retry, 1);
        let retry_load = run(handle, &retry).unwrap();
        let mut r = WireReader(&retry_load);
        assert_eq!(r.u32(), Some(1));
        assert_eq!(r.u8(), Some(1));

        let mut loaded = vec![3u8];
        put_string(&mut loaded, &key);
        put_u64(&mut loaded, 1);
        put_u64(&mut loaded, 1024);
        loaded.push(0);
        let mut detected = [0];
        assert!(kind(0, &[0x1A, 0x45, 0xDF, 0xA3], &mut detected));
        loaded.push(detected[0] + 1);
        let helper_open = run(handle, &loaded).unwrap();
        let mut r = WireReader(&helper_open);
        assert_eq!(r.u32(), Some(1));
        assert_eq!(r.u8(), Some(3));
        assert_eq!(r.string().as_deref(), Some(key.as_str()));
        assert_eq!(r.u64(), Some(1));
        assert_eq!(r.u8(), Some(0));
        assert_eq!(r.i32(), Some(0));
        for _ in 0..3 {
            assert_eq!(r.f64(), Some(0.0));
        }
        assert_eq!(r.u8(), Some(1));

        let mut opened = vec![5u8];
        put_string(&mut opened, &key);
        put_u64(&mut opened, 1);
        put_i64(&mut opened, 77);
        for v in [64i32, 64, 0, 0, 30] {
            put_i32(&mut opened, v);
        }
        opened.push(0);
        let ready = run(handle, &opened).unwrap();
        let mut r = WireReader(&ready);
        assert_eq!(r.u32(), Some(0));
        assert_eq!(r.u32(), Some(1));
        assert_eq!(r.u8(), Some(1));
        assert_eq!(r.string().as_deref(), Some(key.as_str()));
        assert_eq!((r.u32(), r.u32(), r.u8()), (Some(64), Some(64), Some(0)));
        assert_eq!((r.u64(), r.u32(), r.u8()), (Some(0), Some(30), Some(0)));

        let mut render = vec![15u8];
        put_u64(&mut render, 1);
        put_string(&mut render, &key);
        for v in [0u64, 2, 1] {
            put_u64(&mut render, v);
        }
        for v in [8u32, 8] {
            put_u32(&mut render, v);
        }
        let render_out = run(handle, &render).unwrap();
        let mut r = WireReader(&render_out);
        assert_eq!(r.u32(), Some(1));
        assert_eq!(r.u8(), Some(5));

        let mut ok = vec![8u8];
        put_u64(&mut ok, 1);
        put_u64(&mut ok, 32);
        put_u64(&mut ok, 2 * 8 * 32);
        put_u32(&mut ok, 2);
        ok.push(1);
        put_u64(&mut ok, 2);
        ok.push(1);
        let ok_out = run(handle, &ok).unwrap();
        let mut r = WireReader(&ok_out);
        assert_eq!(r.u32(), Some(0));
        assert_eq!(r.u32(), Some(1));
        assert_eq!(r.u8(), Some(3));
        assert_eq!(r.u64(), Some(1));
        assert_eq!((r.u64(), r.u8(), r.u32(), r.u32(), r.u64(), r.u8()), (Some(32), Some(0), Some(8), Some(8), Some(2), Some(1)));
    }
}
