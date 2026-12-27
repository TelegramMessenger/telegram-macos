#![forbid(unsafe_code)]

use std::ops::Range;

const EMOJI: usize = 0;
const RUN: usize = 1;
const LINK: usize = 2;
const MARK: usize = 3;
const WIDTHS: [usize; 4] = [3, 4, 3, 3];

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum ProjectionError {
    InvalidInput,
    TooLarge,
    AllocationFailed,
}

#[derive(Clone, Copy, Debug)]
pub struct Message<'a> {
    pub utf16_length: u32,
    pub starts_with_line_feed: bool,
    pub runs: &'a [[u32; 3]],
    pub marks: &'a [[u32; 3]],
    pub links: &'a [[u32; 2]],
    pub emojis: &'a [[u32; 2]],
}

pub fn project_words(input: &[u32]) -> Result<Vec<u32>, ProjectionError> {
    let (header, rest) = input
        .split_first_chunk::<6>()
        .ok_or(ProjectionError::InvalidInput)?;
    let [
        utf16_length,
        starts_with_line_feed,
        runs,
        marks,
        links,
        emojis,
    ] = *header;
    if starts_with_line_feed > 1 {
        return Err(ProjectionError::InvalidInput);
    }
    let (runs, rest) = take(rest, runs)?;
    let (marks, rest) = take(rest, marks)?;
    let (links, rest) = take(rest, links)?;
    let (emojis, rest) = take(rest, emojis)?;
    if !rest.is_empty() {
        return Err(ProjectionError::InvalidInput);
    }
    project(Message {
        utf16_length,
        starts_with_line_feed: starts_with_line_feed == 1,
        runs,
        marks,
        links,
        emojis,
    })
}

fn take<const N: usize>(
    input: &[u32],
    count: u32,
) -> Result<(&[[u32; N]], &[u32]), ProjectionError> {
    let words = (count as usize)
        .checked_mul(N)
        .ok_or(ProjectionError::TooLarge)?;
    let (group, remaining) = input
        .split_at_checked(words)
        .ok_or(ProjectionError::InvalidInput)?;
    Ok((group.as_chunks::<N>().0, remaining))
}

pub fn project(message: Message<'_>) -> Result<Vec<u32>, ProjectionError> {
    if [
        message.runs.len(),
        message.marks.len(),
        message.links.len(),
        message.emojis.len(),
    ]
    .into_iter()
    .any(|count| count >= u32::MAX as usize)
    {
        return Err(ProjectionError::TooLarge);
    }

    let mut frames = quote_frames(message)?;
    if frames.is_empty() {
        return Ok(vec![0]);
    }
    let mut emoji_destinations = Vec::new();
    emoji_destinations
        .try_reserve_exact(message.emojis.len())
        .map_err(|_| ProjectionError::AllocationFailed)?;
    emoji_destinations.resize(message.emojis.len(), None);
    visit(
        message.emojis,
        &mut frames,
        |_| Route::All,
        |frame, frame_index, source, clip, _| {
            if clip.length == message.emojis[source][1] {
                frame.counts[EMOJI] += 1;
                emoji_destinations[source] = Some(Destination {
                    frame: frame_index,
                    local: frame.counts[EMOJI],
                });
            }
        },
    );
    let ordered = message.emojis.is_empty() && ordered_runs(message.runs);
    if ordered {
        project_ordered_runs(message.runs, &mut frames, None);
    } else {
        visit(
            message.runs,
            &mut frames,
            |run| run_route(run, &emoji_destinations),
            |frame, _, _, _, _| frame.counts[RUN] += 1,
        );
    }
    visit(
        message.links,
        &mut frames,
        |_| Route::All,
        |frame, _, _, _, _| {
            frame.counts[LINK] += 1;
        },
    );
    visit(
        message.marks,
        &mut frames,
        |_| Route::All,
        |frame, _, _, _, _| {
            frame.counts[MARK] += 1;
        },
    );

    let mut words = initialize_reply(&mut frames)?;
    for (index, candidate) in emoji_destinations.iter().enumerate() {
        if let Some(target) = candidate {
            let frame = &mut frames[target.frame];
            let local_start = message.emojis[index][0] - frame.range.start;
            frame.write(
                &mut words,
                EMOJI,
                [index as u32, local_start, message.emojis[index][1]],
            );
        }
    }
    if ordered {
        project_ordered_runs(message.runs, &mut frames, Some(&mut words));
    } else {
        visit(
            message.runs,
            &mut frames,
            |run| run_route(run, &emoji_destinations),
            |frame, _, source, clip, local_emoji| {
                frame.write(
                    &mut words,
                    RUN,
                    [source as u32, clip.start, clip.length, local_emoji],
                );
            },
        );
    }
    visit(
        message.links,
        &mut frames,
        |_| Route::All,
        |frame, _, source, clip, _| {
            frame.write(&mut words, LINK, [source as u32, clip.start, clip.length]);
        },
    );
    visit(
        message.marks,
        &mut frames,
        |_| Route::All,
        |frame, _, source, clip, _| {
            frame.write(&mut words, MARK, [source as u32, clip.start, clip.length]);
        },
    );
    Ok(words)
}

fn ordered_runs(runs: &[[u32; 3]]) -> bool {
    let mut end = 0;
    for chunk in runs.chunks(64) {
        let mut valid = true;
        for &[start, length, emoji] in chunk {
            valid &= (start >= end) & (length != 0) & (emoji == 0);
            end = start.saturating_add(length);
        }
        if !valid {
            return false;
        }
    }
    true
}

fn project_ordered_runs(runs: &[[u32; 3]], frames: &mut [Frame], mut words: Option<&mut [u32]>) {
    let mut first = 0;
    for frame in frames {
        while first < runs.len()
            && runs[first][0].saturating_add(runs[first][1]) <= frame.range.start
        {
            first += 1;
        }
        let mut next = first;
        if let Some(out) = words.as_deref_mut() {
            let count = frame.counts[RUN] as usize;
            next += count;
            let begin = frame.next[RUN];
            let (slots, _) = out[begin..begin + count * 4].as_chunks_mut::<4>();
            for (slot, source) in slots.iter_mut().zip(first..next) {
                let [start, length, _] = runs[source];
                let left = start.max(frame.range.start);
                let right = start.saturating_add(length).min(frame.range.end);
                *slot = [source as u32, left - frame.range.start, right - left, 0];
            }
        } else {
            const GROUP: usize = 16;
            while runs
                .get(next + GROUP - 1)
                .is_some_and(|run| run[0] < frame.range.end)
            {
                next += GROUP;
            }
            while next < runs.len() && runs[next][0] < frame.range.end {
                next += 1;
            }
            frame.counts[RUN] = (next - first) as u32;
        }
        first = next.saturating_sub(1);
    }
}

struct Frame {
    range: Range<u32>,
    counts: [u32; 4],
    next: [usize; 4],
}

impl Frame {
    fn new(range: Range<u32>) -> Self {
        Self {
            range,
            counts: [0; 4],
            next: [0; 4],
        }
    }

    fn clip(&self, start: u32, end: u32) -> Option<Clip> {
        let start = start.max(self.range.start);
        let end = end.min(self.range.end);
        (start < end).then(|| Clip {
            start: start - self.range.start,
            length: end - start,
        })
    }

    fn write<const N: usize>(&mut self, words: &mut [u32], group: usize, item: [u32; N]) {
        let begin = self.next[group];
        self.next[group] += N;
        words[begin..begin + N].copy_from_slice(&item);
    }
}

#[derive(Clone, Copy)]
struct Clip {
    start: u32,
    length: u32,
}

#[derive(Clone, Copy)]
struct Destination {
    frame: usize,
    local: u32,
}

enum Route {
    All,
    One(Destination),
    Omit,
}

fn run_route(run: &[u32; 3], emojis: &[Option<Destination>]) -> Route {
    match run[2].checked_sub(1) {
        None => Route::All,
        Some(index) => match emojis.get(index as usize).copied().flatten() {
            Some(target) => Route::One(target),
            None => Route::Omit,
        },
    }
}

fn visit<const N: usize>(
    ranges: &[[u32; N]],
    frames: &mut [Frame],
    mut route: impl FnMut(&[u32; N]) -> Route,
    mut emit: impl FnMut(&mut Frame, usize, usize, Clip, u32),
) {
    let mut first = 0;
    let mut previous_start = 0;
    let mut unordered = false;
    for (source, range) in ranges.iter().enumerate() {
        let start = range[0];
        let end = start.saturating_add(range[1]);
        if start == end {
            continue;
        }
        match route(range) {
            Route::Omit => {}
            Route::One(target) => {
                let frame = &mut frames[target.frame];
                if let Some(clip) = frame.clip(start, end) {
                    emit(frame, target.frame, source, clip, target.local);
                }
            }
            Route::All => {
                unordered |= start < previous_start;
                if unordered {
                    first = frames.partition_point(|frame| frame.range.end <= start);
                } else {
                    while first < frames.len() && frames[first].range.end <= start {
                        first += 1;
                    }
                }
                previous_start = start;
                for (index, frame) in frames.iter_mut().enumerate().skip(first) {
                    if frame.range.start >= end {
                        break;
                    }
                    let clipped_start = start.max(frame.range.start);
                    let clipped_end = end.min(frame.range.end);
                    let clip = Clip {
                        start: clipped_start - frame.range.start,
                        length: clipped_end - clipped_start,
                    };
                    emit(frame, index, source, clip, 0);
                }
            }
        }
    }
}

fn initialize_reply(frames: &mut [Frame]) -> Result<Vec<u32>, ProjectionError> {
    let count = u32::try_from(frames.len()).map_err(|_| ProjectionError::TooLarge)?;
    let mut length = 1usize;
    for frame in frames.iter_mut() {
        length = length.checked_add(2).ok_or(ProjectionError::TooLarge)?;
        for (group, width) in WIDTHS.into_iter().enumerate() {
            let size = (frame.counts[group] as usize)
                .checked_mul(width)
                .ok_or(ProjectionError::TooLarge)?;
            let start = length.checked_add(1).ok_or(ProjectionError::TooLarge)?;
            frame.next[group] = start;
            length = start.checked_add(size).ok_or(ProjectionError::TooLarge)?;
        }
    }
    let mut words = Vec::new();
    words
        .try_reserve_exact(length)
        .map_err(|_| ProjectionError::AllocationFailed)?;
    words.resize(length, 0);
    words[0] = count;
    for frame in frames {
        let start = frame.next[EMOJI] - 3;
        words[start] = frame.range.start;
        words[start + 1] = frame.range.end - frame.range.start;
        for (index, &offset) in frame.next.iter().enumerate() {
            words[offset - 1] = frame.counts[index];
        }
    }
    Ok(words)
}

fn quote_frames(message: Message<'_>) -> Result<Vec<Frame>, ProjectionError> {
    if message.marks.iter().any(|mark| mark[2] > 4) {
        return Err(ProjectionError::InvalidInput);
    }
    let blocks = message.marks.iter().filter(|mark| mark[2] != 0);
    let mut split = Split {
        frames: Vec::new(),
        cursor: 0,
        cursor_lf: message.starts_with_line_feed,
        start: 0,
        start_lf: message.starts_with_line_feed,
        inside: false,
        end: message.utf16_length,
    };
    if blocks.clone().is_sorted_by_key(|block| block[0]) {
        for &block in blocks {
            split.block(block)?;
        }
    } else {
        let mut ordered = Vec::new();
        for (source, &block) in blocks.enumerate() {
            ordered
                .try_reserve(1)
                .map_err(|_| ProjectionError::AllocationFailed)?;
            ordered.push((block[0], source, block));
        }
        ordered.sort_unstable_by_key(|&(start, source, _)| (start, source));
        for (_, _, block) in ordered {
            split.block(block)?;
        }
    }
    if split.cursor < split.end {
        split.transition(false, split.cursor, split.cursor_lf)?;
    }
    split.append(split.end, true)?;
    Ok(split.frames)
}

struct Split {
    frames: Vec<Frame>,
    cursor: u32,
    cursor_lf: bool,
    start: u32,
    start_lf: bool,
    inside: bool,
    end: u32,
}

impl Split {
    fn block(&mut self, [start, length, flags]: [u32; 3]) -> Result<(), ProjectionError> {
        let Some(end) = start.checked_add(length) else {
            return Ok(());
        };
        if start < self.cursor || end > self.end {
            return Ok(());
        }
        if start > self.cursor {
            self.transition(false, self.cursor, self.cursor_lf)?;
        }
        self.transition(true, start, (flags - 1) & 2 != 0)?;
        self.cursor = end;
        self.cursor_lf = (flags - 1) & 1 != 0;
        Ok(())
    }

    fn transition(&mut self, inside: bool, at: u32, lf: bool) -> Result<(), ProjectionError> {
        if self.inside != inside {
            self.append(at, !self.inside)?;
            self.start = at;
            self.start_lf = lf;
            self.inside = inside;
        }
        Ok(())
    }

    fn append(&mut self, end: u32, trim_line_feed: bool) -> Result<(), ProjectionError> {
        let mut start = self.start;
        if trim_line_feed && self.start_lf && start < end {
            start += 1;
        }
        if start < end {
            self.frames
                .try_reserve(1)
                .map_err(|_| ProjectionError::AllocationFailed)?;
            self.frames.push(Frame::new(start..end));
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[derive(Debug, PartialEq)]
    struct Slice {
        range: [u32; 2],
        emojis: Vec<[u32; 3]>,
        runs: Vec<[u32; 4]>,
        links: Vec<[u32; 3]>,
        marks: Vec<[u32; 3]>,
    }

    fn unpack(words: &[u32]) -> Vec<Slice> {
        let mut rest = &words[1..];
        let mut slices = Vec::new();
        for _ in 0..words[0] {
            let (range, remaining) = rest.split_first_chunk::<2>().unwrap();
            let (emojis, remaining) = take(&remaining[1..], remaining[0]).unwrap();
            let (runs, remaining) = take(&remaining[1..], remaining[0]).unwrap();
            let (links, remaining) = take(&remaining[1..], remaining[0]).unwrap();
            let (marks, remaining) = take(&remaining[1..], remaining[0]).unwrap();
            slices.push(Slice {
                range: *range,
                emojis: emojis.to_vec(),
                runs: runs.to_vec(),
                links: links.to_vec(),
                marks: marks.to_vec(),
            });
            rest = remaining;
        }
        assert!(rest.is_empty());
        slices
    }

    #[test]
    fn empty_and_plain_leading_line_feed() {
        assert_eq!(project_words(&[0, 0, 0, 0, 0, 0]), Ok(vec![0]));
        assert_eq!(
            project_words(&[4, 1, 1, 0, 0, 0, 0, 4, 0]),
            Ok(vec![1, 1, 3, 0, 1, 0, 0, 3, 0, 0, 0]),
        );
    }

    #[test]
    fn clips_ranges_and_keeps_only_whole_local_emojis() {
        let result = project(Message {
            utf16_length: 9,
            starts_with_line_feed: true,
            runs: &[
                [4, 2, 2],
                [0, 9, 0],
                [3, 4, 3],
                [7, 2, 1],
                [4, 3, u32::MAX],
                [2, 3, 0],
            ],
            marks: &[[4, 3, 2], [1, 8, 0]],
            links: &[[8, 1], [2, 5], [1, 8]],
            emojis: &[[7, 1], [4, 2], [3, 2]],
        })
        .unwrap();
        let slices = unpack(&result);
        assert_eq!(
            slices.iter().map(|slice| slice.range).collect::<Vec<_>>(),
            [[1, 3], [4, 3], [8, 1]]
        );
        assert!(slices[0].emojis.is_empty());
        assert_eq!(slices[0].runs, [[1, 0, 3, 0], [5, 1, 2, 0]]);
        assert_eq!(slices[0].links, [[1, 1, 2], [2, 0, 3]]);
        assert_eq!(slices[1].emojis, [[1, 0, 2]]);
        assert_eq!(slices[1].runs, [[0, 0, 2, 1], [1, 0, 3, 0], [5, 0, 1, 0]]);
        assert_eq!(slices[1].marks, [[0, 0, 3], [1, 0, 3]]);
        assert_eq!(slices[2].runs, [[1, 0, 1, 0]]);
        assert_eq!(slices[2].links, [[0, 0, 1], [2, 0, 1]]);
    }

    #[test]
    fn ordered_runs_cross_blocks_and_skip_trimmed_line_feeds() {
        let result = project(Message {
            utf16_length: 18,
            starts_with_line_feed: true,
            runs: &[
                [0, 1, 0],
                [1, 8, 0],
                [9, 1, 0],
                [11, 1, 0],
                [14, 1, 0],
                [15, u32::MAX, 0],
            ],
            marks: &[[3, 3, 2], [8, 1, 2], [12, 2, 1]],
            links: &[],
            emojis: &[],
        })
        .unwrap();
        let slices = unpack(&result);
        assert_eq!(slices.len(), 7);
        assert_eq!(slices[0].runs, [[1, 0, 2, 0]]);
        assert_eq!(slices[1].runs, [[1, 0, 3, 0]]);
        assert_eq!(slices[2].runs, [[1, 0, 1, 0]]);
        assert_eq!(slices[3].runs, [[1, 0, 1, 0]]);
        assert_eq!(slices[4].runs, [[3, 1, 1, 0]]);
        assert!(slices[5].runs.is_empty());
        assert_eq!(slices[6].runs, [[4, 0, 1, 0], [5, 1, 3, 0]]);
    }

    #[test]
    fn runs_starting_at_the_slice_end_stay_in_the_next_slice() {
        let runs: Vec<_> = (0..96).map(|i| [3 * i, 3, 0]).collect();
        for boundary in [15, 16, 17, 31, 32, 33, 63, 64, 65] {
            let at = boundary * 3;
            let words = project(Message {
                utf16_length: 288,
                starts_with_line_feed: false,
                runs: &runs,
                marks: &[[at, 4, 1]],
                links: &[],
                emojis: &[],
            })
            .unwrap();
            let slices = unpack(&words);
            assert_eq!(slices[0].runs.len(), boundary as usize);
            assert_eq!(
                slices[1].runs,
                [[boundary, 0, 3, 0], [boundary + 1, 3, 1, 0]]
            );
            assert_eq!(slices[2].runs[0], [boundary + 1, 0, 2, 0]);
            assert_eq!(slices[2].runs.len(), 95 - boundary as usize);
        }
    }

    #[test]
    fn run_validation_keeps_the_previous_end_between_chunks() {
        let mut runs: Vec<_> = (0..300).map(|i| [3 * i, 3, 0]).collect();
        assert!(ordered_runs(&runs));
        for index in [0, 63, 64, 127, 128, 255, 256, 299] {
            let original = runs[index];
            for invalid in [[0, 0, 0], [original[0], 3, 1], [1, 4, 0]] {
                runs[index] = invalid;
                assert!(!ordered_runs(&runs));
            }
            runs[index] = original;
        }
    }

    #[test]
    fn sorts_only_the_splitters_and_keeps_ties_in_source_order() {
        let result = project(Message {
            utf16_length: 10,
            starts_with_line_feed: false,
            runs: &[],
            marks: &[[6, 2, 1], [2, 4, 1], [2, 2, 1]],
            links: &[],
            emojis: &[],
        })
        .unwrap();
        let slices = unpack(&result);
        assert_eq!(
            slices.iter().map(|slice| slice.range).collect::<Vec<_>>(),
            [[0, 2], [2, 6], [8, 2]]
        );
        assert_eq!(slices[1].marks, [[0, 4, 2], [1, 0, 4], [2, 0, 2]]);
    }

    #[test]
    fn zero_length_block_at_a_line_feed_and_overlong_annotations() {
        let result = project(Message {
            utf16_length: 6,
            starts_with_line_feed: false,
            runs: &[],
            marks: &[[2, 0, 4], [4, u32::MAX, 1]],
            links: &[[1, u32::MAX], [u32::MAX, u32::MAX]],
            emojis: &[],
        })
        .unwrap();
        let slices = unpack(&result);
        assert_eq!(
            slices.iter().map(|slice| slice.range).collect::<Vec<_>>(),
            [[0, 2], [3, 3]]
        );
        assert_eq!(slices[1].links, [[0, 0, 3]]);
        assert_eq!(slices[1].marks, [[1, 1, 2]]);
    }

    #[test]
    fn rejects_invalid_packed_input_without_reading_past_it() {
        for input in [
            &[][..],
            &[10, 2, 0, 0, 0, 0],
            &[10, 0, 1, 0, 0, 0, 1, 2],
            &[10, 0, 0, 0, 0, 0, 1],
            &[10, 0, 0, 1, 0, 0, 1, 2, 5],
        ] {
            assert_eq!(project_words(input), Err(ProjectionError::InvalidInput));
        }
    }
}
