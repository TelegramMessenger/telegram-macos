use std::ops::Range;

pub(crate) use telegram_jpeg_2000::each;
use telegram_jpeg_2000::most_threads;

const LEAST_PIXELS: usize = 1 << 16;
const PART: usize = 256;
const BAND: usize = 32;

pub(crate) fn threads(pixels: usize) -> usize {
    (pixels / LEAST_PIXELS).clamp(1, most_threads())
}

pub(crate) fn bands<Item: Send>(
    output: &mut [Item],
    line: usize,
    threads: usize,
    mut allowed: impl FnMut(Range<usize>) -> usize,
    work: impl Fn(usize, &mut [Item]) + Sync,
) -> bool {
    for (part, output) in output.chunks_mut(PART * threads * line).enumerate() {
        let first = part * PART * threads;
        let rows = output.len() / line;
        let count = allowed(first..first + rows);
        let bands = output[..count * line].chunks_mut(BAND * line).enumerate();
        each(bands, threads, || {}, |(band, output)| work(first + band * BAND, output));
        if count < rows {
            return false;
        }
    }
    true
}

#[test]
fn bands_visit_every_allowed_row_once_with_any_number_of_threads() {
    let line = 3;
    for rows in [1, 31, 33, 512, 1100] {
        for limit in [0, 1, 40, 512, 700, usize::MAX] {
            for threads in [1, 2, 8, 50] {
                let mut left = limit;
                let allowed = |rows: Range<usize>| {
                    let count = rows.len().min(left);
                    left -= count;
                    count
                };
                let mut output = vec![0; rows * line];
                let done = bands(&mut output, line, threads, allowed, |first, output| {
                    for (row, output) in (first..).zip(output.chunks_mut(line)) {
                        output.iter_mut().for_each(|cell| *cell += row + 1)
                    }
                });
                let expected: Vec<_> =
                    (0..rows * line).map(|i| if i / line < limit { i / line + 1 } else { 0 }).collect();
                assert_eq!((done, output), (rows <= limit, expected));
            }
        }
    }
}
