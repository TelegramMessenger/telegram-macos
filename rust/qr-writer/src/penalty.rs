use crate::squares::{Canvas, Lanes, Marks, PATTERNS};

const LINES_IN_SMALL_COUNTS: usize = 31;

type Line<const W: usize> = [[Lanes; W]; 2];

#[derive(Clone, Copy)]
struct Seen<const W: usize> {
    square: Line<W>,
    change: Line<W>,
    recent: Line<W>,
    core: Line<W>,
    not_quiet: Line<W>,
}

impl<const W: usize> Seen<W> {
    const EMPTY: Self = Self {
        square: [[[0; 8]; W]; 2],
        change: [[[u64::MAX; 8]; W]; 2],
        recent: [[[u64::MAX; 8]; W]; 2],
        core: [[[0; 8]; W]; 2],
        not_quiet: [[[u64::MAX; 8]; W]; 2],
    };

    #[inline(never)]
    fn history() -> Box<[Self; 8]> {
        vec![Self::EMPTY; 8].try_into().unwrap_or_else(|_| unreachable!())
    }
}

struct Found<const W: usize> {
    run: Line<W>,
    start: Line<W>,
    finder: Line<W>,
    block: Line<W>,
}

struct Counter<const W: usize> {
    small: [[[u8; 64]; W]; 2],
    sums: Lanes,
}

impl<const W: usize> Counter<W> {
    fn new() -> Counter<W> {
        Counter { small: [[[0; 64]; W]; 2], sums: [0; 8] }
    }

    fn add(&mut self, side: usize, bits: &[Lanes; W]) {
        for (counts, bits) in self.small[side].iter_mut().zip(bits) {
            let mut bytes = [0; 64];
            for (part, bits) in bytes.as_chunks_mut().0.iter_mut().zip(bits) {
                *part = bits.to_ne_bytes();
            }
            for (count, byte) in counts.iter_mut().zip(bytes) {
                *count += byte.count_ones() as u8;
            }
        }
    }

    fn sum(&mut self) {
        for counts in self.small.as_flattened_mut() {
            for (sum, part) in self.sums.iter_mut().zip(counts.as_chunks().0) {
                let counts = u64::from_ne_bytes(*part);
                let pairs = (counts & 0x00FF_00FF_00FF_00FF) + (counts >> 8 & 0x00FF_00FF_00FF_00FF);
                *sum += pairs.wrapping_mul(0x0001_0001_0001_0001) >> 48;
            }
            *counts = [0; 64];
        }
    }
}

#[inline(never)]
pub fn best_mask<const W: usize>(canvas: &Canvas<W>, marks: &[Marks<W>; 8]) -> usize {
    let penalties = penalties(canvas, marks);
    let mut best = 0;
    for mask in 1..8 {
        if penalties[mask] < penalties[best] {
            best = mask;
        }
    }
    best
}

pub fn penalties<const W: usize>(canvas: &Canvas<W>, marks: &[Marks<W>; 8]) -> [u64; 8] {
    let size = canvas.free.len();
    let (count, outside) = ((size * size) as u64, ((W * 64 - size) * (size / 2)) as u64);
    let empty = [[[0; 8]; W]; 2];
    let mut found = Found { run: empty, start: empty, finder: empty, block: empty };
    let (mut small, mut large);
    let seen = if W == 1 {
        small = [Seen::EMPTY; 8];
        &mut small
    } else {
        large = Seen::history();
        &mut *large
    };
    let mut rows = seen.each_mut();
    let [mut runs, mut starts, mut finders, mut blocks, mut dark] = [(); 5].map(|_| Counter::<W>::new());
    for y in 0..size {
        let [now, one, two, _, four, five, _, seven] = &mut rows;
        draw(&mut now.square, canvas, marks, y);
        if y == 0 {
            one.square = now.square.map(|side| side.map(|lanes| lanes.map(|bits| !bits)));
        }
        find(now, one, two, four, five, seven, &mut found);
        for side in 0..2 {
            runs.add(side, &found.run[side]);
            starts.add(side, &found.start[side]);
            if y >= 10 {
                finders.add(side, &found.finder[side]);
            }
        }
        blocks.add(0, &found.block[0]);
        dark.add(0, &now.square[0]);
        rows.rotate_right(1);
        if y % LINES_IN_SMALL_COUNTS == LINES_IN_SMALL_COUNTS - 1 || y + 1 == size {
            [&mut runs, &mut starts, &mut finders, &mut blocks, &mut dark].into_iter().for_each(Counter::sum);
        }
    }
    std::array::from_fn(|mask| {
        let balance = ((dark.sums[mask] - outside) * 20).abs_diff(count * 10) / count * 10;
        let runs = runs.sums[mask] + starts.sums[mask] * 2;
        runs + finders.sums[mask] * 40 + blocks.sums[mask] * 3 + balance
    })
}

fn draw<const W: usize>(squares: &mut Line<W>, canvas: &Canvas<W>, marks: &[Marks<W>; 8], y: usize) {
    let free = &canvas.free[y];
    for (side, words) in squares.iter_mut().enumerate() {
        let (line, patterns) = (&canvas.lines[side][y], &PATTERNS[side][y % 12]);
        for (word, lanes) in words.iter_mut().enumerate() {
            for mask in 0..8 {
                lanes[mask] = line[word] ^ patterns[word][mask] & free[word];
            }
        }
        if y == 8 {
            for mask in 0..8 {
                (0..W).for_each(|word| words[word][mask] |= marks[mask][side][word]);
            }
        } else if y < 9 || y >= canvas.free.len() - 8 {
            for mask in 0..8 {
                words[0][mask] |= (marks[mask][1 - side][y / 64] >> (y % 64) & 1) << 8;
            }
        }
    }
}

fn find<const W: usize>(
    now: &mut Seen<W>,
    one: &Seen<W>,
    two: &Seen<W>,
    four: &Seen<W>,
    five: &Seen<W>,
    seven: &Seen<W>,
    found: &mut Found<W>,
) {
    let square = now.square.as_flattened().as_flattened();
    let [change, recent, core, not_quiet] = [&mut now.change, &mut now.recent, &mut now.core, &mut now.not_quiet]
        .map(|line| line.as_flattened_mut().as_flattened_mut());
    let [run, start, finder, block] = [&mut found.run, &mut found.start, &mut found.finder, &mut found.block]
        .map(|line| line.as_flattened_mut().as_flattened_mut());
    let [one_square, one_change, two_change, two_recent, four_change, four_core, five_change, seven_not_quiet] =
        [&one.square, &one.change, &two.change, &two.recent, &four.change, &four.core, &five.change, &seven.not_quiet]
            .map(|line| line.as_flattened().as_flattened());
    for lane in 0..W * 16 {
        change[lane] = square[lane] ^ one_square[lane];
        recent[lane] = change[lane] | one_change[lane];
        not_quiet[lane] = recent[lane] | two_change[lane] | square[lane];
        core[lane] =
            change[lane] & one_change[lane] & !two_recent[lane] & four_change[lane] & five_change[lane] & square[lane];
        run[lane] = !(recent[lane] | two_recent[lane]);
        start[lane] = run[lane] & four_change[lane];
        finder[lane] = core[lane] & !seven_not_quiet[lane] | four_core[lane] & !not_quiet[lane];
    }
    for lane in 0..W * 8 {
        let beside = square[lane] >> 1 | square[lane + 8] << 63;
        let changes = change[lane] | change[lane] >> 1 | change[lane + 8] << 63;
        block[lane] = !(changes | square[lane] ^ beside);
    }
}
