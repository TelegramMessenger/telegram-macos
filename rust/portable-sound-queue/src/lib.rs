#![forbid(unsafe_code)]

pub mod film;
mod sound;

pub use sound::Sound;
use std::collections::VecDeque;

const DEVICE_BUFFER: f64 = 0.5;
const PATIENCE: f64 = 0.3;
const LONGEST_PAUSE: f64 = 0.25;
const FAR_APART: f64 = 0.1;
const SETTLING: f64 = 0.2;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct CopySpan<T> {
    pub token: T,
    pub source_frame: usize,
    pub destination_frame: usize,
    pub frames: usize,
}

pub trait Output {
    type Token: Copy;

    fn copy(&mut self, span: CopySpan<Self::Token>);

    fn retire(&mut self, token: Self::Token);
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Follow {
    from: i64,
    pub until: f64,
    time: f64,
    rate: f64,
    pub starting: bool,
    short: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Render {
    Empty,
    Starved { notify: bool, release_clock: bool },
    Filled { frames: usize, follow: Follow },
}

#[derive(Clone, Copy)]
struct Chunk<T> {
    token: T,
    start: i64,
    offset: usize,
    frames: i64,
}

pub struct Queue<T: Copy> {
    sample_rate: i64,
    chunks: VecDeque<Chunk<T>>,
    queued: i64,
    position: i64,
    in_gap: bool,
    handed: Option<i64>,
    driving: bool,
    measuring: bool,
    waiting: Option<f64>,
    device_lead: f64,
    settles_until: f64,
    last_render: f64,
    last_length: f64,
    closed: bool,
}

impl<T: Copy> Queue<T> {
    pub fn new(sample_rate: i64) -> Option<Self> {
        (sample_rate > 0).then(|| Self {
            sample_rate,
            chunks: VecDeque::new(),
            queued: 0,
            position: 0,
            in_gap: false,
            handed: None,
            driving: false,
            measuring: false,
            waiting: None,
            device_lead: 0.0,
            settles_until: 0.0,
            last_render: 0.0,
            last_length: 0.0,
            closed: false,
        })
    }

    pub fn has_room(&self) -> bool {
        !self.closed && self.queued < self.sample_rate
    }

    pub fn append(&mut self, token: T, frames: usize, at: f64) -> bool {
        let Some(start) = self.frame(at) else { return false };
        let Ok(frames) = i64::try_from(frames) else { return false };
        let Some(queued) = self.queued.checked_add(frames) else { return false };
        if self.closed || frames == 0 || start.checked_add(frames).is_none() {
            return false;
        }
        self.chunks.push_back(Chunk { token, start, offset: 0, frames });
        self.queued = queued;
        true
    }

    pub fn chunk_count(&self) -> usize {
        self.chunks.len()
    }

    pub fn is_driving(&self) -> bool {
        self.driving
    }

    pub fn is_open(&self) -> bool {
        !self.closed
    }

    pub fn aligns_on_render(&self) -> bool {
        !self.closed && (!self.driving || self.waiting.is_some())
    }

    pub fn render(
        &mut self,
        wanted: usize,
        now: f64,
        rate: f64,
        played: impl FnOnce() -> f64,
        output: &mut impl Output<Token = T>,
    ) -> Render {
        if self.closed || !positive(rate) { return Render::Empty; }
        let wanted = i64::try_from(wanted).unwrap_or(i64::MAX);
        self.last_render = now;
        self.last_length = self.seconds(wanted) / rate;
        if self.waiting.is_some() { self.driving = false; }
        if !self.driving {
            if let Some(played) = self.frame(played()) { self.align(played); }
        }
        self.drop_before(self.position, output);
        if self.chunks.is_empty() || wanted == 0 {
            if self.driving {
                self.waiting = Some(now);
                return Render::Starved { notify: true, release_clock: false };
            }
            if self.waiting.is_some_and(|then| now - then >= PATIENCE) {
                self.hold(None);
                return Render::Starved { notify: true, release_clock: true };
            }
            return Render::Empty;
        }

        let from = self.position;
        let written = self.plan(wanted, output);
        if written == 0 { return Render::Empty; }
        Render::Filled {
            frames: written as usize,
            follow: Follow {
                from,
                until: self.seconds(self.position),
                time: now,
                rate,
                starting: !self.driving,
                short: written < wanted,
            },
        }
    }

    pub fn finish_follow(&mut self, follow: Follow, estimate: f64) -> f64 {
        let start = self.seconds(follow.from);
        let anchor = if !self.driving {
            self.driving = true;
            self.measuring = false;
            self.settles_until = follow.time + DEVICE_BUFFER;
            start - self.device_lead
        } else {
            let lead = start - estimate;
            if self.measuring {
                self.measuring = false;
                self.device_lead = lead.max(0.0).min(DEVICE_BUFFER);
                self.settles_until = follow.time + DEVICE_BUFFER;
            } else if follow.time < self.settles_until && lead > self.device_lead {
                self.device_lead = lead.min(DEVICE_BUFFER);
            }
            let error = lead - self.device_lead;
            if error.abs() > FAR_APART * follow.rate.max(1.0) {
                start - self.device_lead
            } else {
                estimate + error * (self.last_length / SETTLING).min(1.0)
            }
        };
        self.waiting = follow.short.then_some(follow.time);
        anchor
    }

    pub fn flush(
        &mut self,
        rate: f64,
        now: impl FnOnce() -> f64,
        output: &mut impl Output<Token = T>,
    ) -> bool {
        self.clear(output);
        self.handed = None;
        let hold = self.driving && positive(rate);
        if hold { self.hold(Some(now())); }
        self.driving = false;
        hold
    }

    pub fn close(&mut self, output: &mut impl Output<Token = T>) {
        self.closed = true;
        self.pause();
        self.clear(output);
    }

    pub fn hold(&mut self, when: Option<f64>) {
        self.driving = false;
        self.waiting = when;
    }

    pub fn pause(&mut self) {
        self.hold(None);
    }

    pub fn forget(&mut self) {
        self.handed = None;
    }

    pub fn measure_again(&mut self) {
        self.measuring = true;
    }

    pub fn play_silently(&mut self) -> bool {
        let release = self.driving || self.waiting.is_some();
        if release { self.hold(None); }
        release
    }

    pub fn tick(
        &mut self,
        now: f64,
        rate: f64,
        sync: impl FnOnce(bool, bool) -> f64,
        output: &mut impl Output<Token = T>,
    ) -> bool {
        let (release, should_drop) = self.begin_tick(now, rate);
        if release || should_drop {
            let played = sync(release, should_drop);
            if should_drop { self.finish_tick(played, output); }
        }
        release
    }

    pub fn begin_tick(&mut self, now: f64, rate: f64) -> (bool, bool) {
        if self.closed || !positive(rate) { return (false, false); }
        let release = self.waiting.is_some_and(|then| now - then >= PATIENCE)
            || (self.driving && now - self.last_render >= LONGEST_PAUSE.max(3.0 * self.last_length));
        if release { self.hold(None); }
        (release, !self.driving && self.waiting.is_none())
    }

    pub fn finish_tick(&mut self, played: f64, output: &mut impl Output<Token = T>) {
        if let Some(frame) = self.frame(played) { self.drop_before(frame, output); }
    }

    fn align(&mut self, played: i64) {
        self.in_gap = false;
        if let (Some(handed), Some(head)) = (self.handed, self.chunks.front())
            && head.start.abs_diff(handed) <= self.contiguous() as u64
            && handed >= played
            && self.seconds(handed.saturating_sub(played)) <= DEVICE_BUFFER
        {
            self.position = handed;
            self.device_lead = self.seconds(handed.saturating_sub(played));
        } else {
            self.position = played;
            self.device_lead = 0.0;
        }
    }

    fn plan(&mut self, wanted: i64, output: &mut impl Output<Token = T>) -> i64 {
        let contiguous = self.contiguous() as u64;
        let mut written = 0;
        while written < wanted {
            let Some(head) = self.chunks.front().copied() else { break };
            let mut gap = head.start.saturating_sub(self.position);
            if !self.in_gap && gap.unsigned_abs() <= contiguous { gap = 0; }
            self.in_gap = gap > wanted - written;
            if gap > 0 {
                let quiet = gap.min(wanted - written);
                written += quiet;
                self.position += quiet;
                continue;
            }

            let late = gap.saturating_neg();
            let take = (head.frames - late).min(wanted - written).max(0);
            let used = head.frames.min(late + take);
            if take > 0 {
                output.copy(CopySpan {
                    token: head.token,
                    source_frame: head.offset + late as usize,
                    destination_frame: written as usize,
                    frames: take as usize,
                });
                written += take;
                self.position = self.position.saturating_add(take);
            }
            self.queued -= used;
            if used == head.frames {
                self.chunks.pop_front();
                output.retire(head.token);
            } else if let Some(head) = self.chunks.front_mut() {
                head.start = self.position;
                head.offset += used as usize;
                head.frames -= used;
            }
        }
        self.handed = Some(self.position);
        written
    }

    fn drop_before(&mut self, played: i64, output: &mut impl Output<Token = T>) {
        while let Some(head) = self.chunks.front().copied() {
            if head.start.saturating_add(head.frames) > played { break; }
            self.queued -= head.frames;
            self.chunks.pop_front();
            output.retire(head.token);
        }
    }

    fn clear(&mut self, output: &mut impl Output<Token = T>) {
        for head in std::mem::take(&mut self.chunks) { output.retire(head.token); }
        self.queued = 0;
    }

    fn contiguous(&self) -> i64 { self.sample_rate / 500 }

    fn seconds(&self, frames: i64) -> f64 {
        frames as f64 / self.sample_rate as f64
    }

    fn frame(&self, seconds: f64) -> Option<i64> {
        let frames = (seconds * self.sample_rate as f64).round();
        (frames.abs() < 1e15).then_some(frames as i64)
    }
}

fn positive(rate: f64) -> bool { rate > 0.0 }

#[cfg(test)]
mod tests {
    use super::*;

    #[derive(Default)]
    struct Retire(usize);

    impl Output for Retire {
        type Token = u64;

        fn copy(&mut self, _: CopySpan<u64>) {}
        fn retire(&mut self, _: u64) {
            self.0 += 1;
        }
    }

    #[test]
    fn explicit_reset_releases_peak_metadata_capacity() {
        let mut queue = Queue::new(1_000).unwrap();
        let mut output = Retire::default();
        for token in 0..2_048 {
            assert!(queue.append(token, 1, 0.0));
        }
        assert!(queue.chunks.capacity() >= 2_048);
        assert!(!queue.flush(0.0, || panic!("not driving"), &mut output));
        assert_eq!(queue.chunks.capacity(), 0);
        assert_eq!(output.0, 2_048);

        for token in 0..2_048 {
            assert!(queue.append(token, 1, 1.0));
        }
        queue.close(&mut output);
        assert_eq!(queue.chunks.capacity(), 0);
        assert_eq!(output.0, 4_096);
    }
}
