#![forbid(unsafe_code)]

pub mod message;

use std::ops::Range;

const BUTTON_HEIGHT: f64 = 32.0;
const BUTTON_SPACING: f64 = 6.0;
const BUTTONS_PER_ROW: usize = 8;
const LIMIT: i64 = 1 << 32;
const MAX_COLUMNS: usize = 1 << 20;

fn min<T: PartialOrd>(x: T, y: T) -> T {
    if y < x { y } else { x }
}

fn max<T: PartialOrd>(x: T, y: T) -> T {
    if y >= x { y } else { x }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TableCell {
    pub row: usize,
    pub columns: Range<usize>,
    pub minimum: i64,
    pub preferred: i64,
}

fn spread(widths: &mut [i64], delta: i64) {
    if delta <= 0 || widths.is_empty() {
        return;
    }
    let base = delta / widths.len() as i64;
    let tail = delta % widths.len() as i64;
    for (offset, width) in widths.iter_mut().enumerate() {
        *width += base + i64::from((offset as i64) < tail);
    }
}

fn span_width(widths: &[i64], border: i64) -> i64 {
    widths.iter().sum::<i64>() + (widths.len() as i64 - 1).max(0) * border
}

fn narrow(widths: &mut [i64], floors: &[i64], spanned: &mut [&TableCell], room: i64, border: i64) {
    spanned.sort_by_key(|c| c.columns.end);
    let mut cells = spanned.iter().peekable();
    let mut least = vec![0; widths.len() + 1];
    for end in 1..=widths.len() {
        least[end] = least[end - 1] + floors[end - 1];
        while let Some(cell) = cells.next_if(|c| c.columns.end == end) {
            let gaps = (cell.columns.end - cell.columns.start) as i64 - 1;
            least[end] = least[end].max(least[cell.columns.start] + cell.minimum - gaps * border);
        }
    }
    let narrowest = least[widths.len()];
    let excess = widths.iter().sum::<i64>() - narrowest;
    if excess <= 0 {
        return;
    }
    let kept = i128::from((room - narrowest).max(0));
    let mut before = 0;
    let mut placed = 0;
    for (width, &low) in widths.iter_mut().zip(&least[1..]) {
        before += *width;
        let end = low + (i128::from(before - low) * kept).div_euclid(i128::from(excess)) as i64;
        *width = end - placed;
        placed = end;
    }
}

/// `None` for a cell outside the columns, more than 2^20 columns or cells, or a number beyond 2^32.
pub fn column_widths(
    cells: &[TableCell],
    columns: usize,
    empty_minimum: i64,
    available: i64,
    border: i64,
) -> Option<Vec<i64>> {
    let small = |value: i64| (-LIMIT..=LIMIT).contains(&value);
    if columns > MAX_COLUMNS
        || cells.len() > MAX_COLUMNS
        || ![empty_minimum, available, border].into_iter().all(small)
        || cells.iter().any(|c| {
            c.columns.start > c.columns.end || c.columns.end > columns || !small(c.minimum) || !small(c.preferred)
        })
    {
        return None;
    }
    let mut widths = vec![empty_minimum; columns];
    if columns == 0 {
        return Some(widths);
    }
    let span = |cell: &TableCell| cell.columns.end - cell.columns.start;
    let mut spanned = Vec::new();
    for cell in cells {
        match span(cell) {
            0 => (),
            1 => {
                let width = &mut widths[cell.columns.start];
                *width = (*width).max(cell.minimum);
            }
            _ => spanned.push(cell),
        }
    }
    spanned.sort_by_key(|c| (span(c), c.row, c.columns.start));
    let floors = widths.clone();

    // Keeps every sum inside i64.
    let too_wide = |widths: &[i64]| widths.iter().any(|&w| !(-LIMIT * 16..=LIMIT * 16).contains(&w));
    for cell in &spanned {
        let part = &mut widths[cell.columns.clone()];
        spread(part, cell.minimum - span_width(part, border));
        if too_wide(part) {
            return None;
        }
    }

    let mut extra = available - (widths.iter().sum::<i64>() + (columns as i64 + 1) * border);
    if extra < 0 && !spanned.is_empty() {
        narrow(&mut widths, &floors, &mut spanned, available - (columns as i64 + 1) * border, border);
    }
    if extra <= 0 {
        return Some(widths);
    }

    let mut deficits = vec![0; columns];
    for cell in cells.iter().filter(|c| span(c) == 1) {
        let column = cell.columns.start;
        deficits[column] = max(deficits[column], cell.preferred - widths[column]);
    }
    while extra > 0 {
        let active = deficits.iter().filter(|&&d| d > 0).count();
        if active == 0 {
            break;
        }
        let step = (extra / active as i64).max(1);
        for (width, deficit) in widths.iter_mut().zip(&mut deficits) {
            if *deficit > 0 && extra > 0 {
                let delta = (*deficit).min(step).min(extra);
                *width += delta;
                *deficit -= delta;
                extra -= delta;
            }
        }
    }

    for cell in &spanned {
        if extra <= 0 {
            break;
        }
        let part = &mut widths[cell.columns.clone()];
        let delta = (cell.preferred - span_width(part, border)).max(0).min(extra);
        spread(part, delta);
        extra -= delta;
    }
    spread(&mut widths, extra);
    Some(widths)
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Frame {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

fn fitted([width, height]: [f64; 2], available: f64, cap: Option<f64>) -> [f64; 2] {
    if !(width > 0.0 && height > 0.0) {
        return [available, height];
    }
    let scale = min(min(1.0, available / width), cap.map_or(1.0, |limit| limit / height));
    [(width * scale).floor(), (height * scale).floor()]
}

fn media_origin(inset: f64, available: f64, width: f64, bleed: f64, compact: bool) -> f64 {
    if compact && bleed <= 0.0 {
        inset
    } else {
        inset - bleed + ((available - width) / 2.0).floor()
    }
}

pub fn media_frame(
    natural: [f64; 2],
    column: f64,
    inset: f64,
    mut bleed: f64,
    cap_height: bool,
    compact: bool,
    radius: f64,
) -> (Frame, f64) {
    let mut available = column + 2.0 * bleed;
    let mut size = fitted(natural, available, None);
    if bleed > 0.0 && size[0] < available - 0.5 {
        bleed = 0.0;
        available = column;
        size = fitted(natural, available, None);
    }
    if cap_height && size[1] > min(1000.0, available) {
        bleed = 0.0;
        available = column;
        size = fitted(natural, available, Some(min(1000.0, available)));
    }
    let [width, height] = size;
    let x = media_origin(inset, available, width, bleed, compact);
    (Frame { x, y: 0.0, width, height }, if bleed > 0.0 { 0.0 } else { radius })
}

/// The frames in the order of the buttons and the height of all rows.
#[derive(Debug, Default, PartialEq)]
pub struct Buttons {
    pub frames: Vec<Frame>,
    pub height: f64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Alignment {
    Justify,
    Left,
    Center,
    Right,
}

pub fn justified_buttons(count: usize, available: f64, inset: f64, rtl: bool) -> Buttons {
    let mut frames = Vec::with_capacity(count);
    let mut y = 0.0;
    for start in (0..count).step_by(BUTTONS_PER_ROW) {
        let in_row = BUTTONS_PER_ROW.min(count - start);
        let gaps = in_row - 1;
        let spacing = if gaps == 0 { 0.0 } else { min(BUTTON_SPACING, available / gaps as f64) };
        let width = max(0.0, (available - spacing * gaps as f64) / in_row as f64);
        for position in 0..in_row {
            let column = if rtl { in_row - 1 - position } else { position };
            let x = inset + column as f64 * (width + spacing);
            frames.push(Frame { x, y, width, height: BUTTON_HEIGHT });
        }
        y += BUTTON_HEIGHT + BUTTON_SPACING;
    }
    Buttons { frames, height: max(0.0, y - BUTTON_SPACING) }
}

/// `widths` is the natural width of each button.
pub fn hugging_buttons(widths: &[f64], alignment: Alignment, available: f64, inset: f64, rtl: bool) -> Buttons {
    let mut frames = vec![Frame::default(); widths.len()];
    let width_of = |index: usize| min(available, widths[index]);
    let mut y = 0.0;
    let mut place = |row: Range<usize>| {
        let row_width = row.clone().fold(0.0, |sum, i| sum + width_of(i)) + BUTTON_SPACING * (row.len() as f64 - 1.0);
        let slack = max(0.0, available - row_width);
        let offset = match alignment {
            Alignment::Justify => 0.0,
            Alignment::Left => {
                if rtl {
                    slack
                } else {
                    0.0
                }
            }
            Alignment::Center => slack / 2.0,
            Alignment::Right => {
                if rtl {
                    0.0
                } else {
                    slack
                }
            }
        };
        let mut x = inset + offset;
        for position in row.clone() {
            let index = if rtl { row.end - 1 - (position - row.start) } else { position };
            let width = width_of(index);
            frames[index] = Frame { x, y, width, height: BUTTON_HEIGHT };
            x += width + BUTTON_SPACING;
        }
        y += BUTTON_HEIGHT + BUTTON_SPACING;
    };
    let mut start = 0;
    let mut current = 0.0;
    for index in 0..widths.len() {
        let width = width_of(index);
        let projected = current + BUTTON_SPACING + width;
        if index == start {
            current = width;
        } else if projected > available || index - start >= BUTTONS_PER_ROW {
            place(start..index);
            start = index;
            current = width;
        } else {
            current = projected;
        }
    }
    if start < widths.len() {
        place(start..widths.len());
    }
    Buttons { frames, height: max(0.0, y - BUTTON_SPACING) }
}

/// What the gap needs to know about a block. `credit` is whether its caption has a credit that is not empty.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Block {
    Unsupported,
    Heading,
    Paragraph,
    Thinking,
    List,
    Details,
    ButtonRow,
    Anchor,
    Cover,
    ChannelBanner,
    RelatedArticles,
    /// A picture, video, slideshow or collage.
    Media {
        credit: bool,
    },
    Map {
        credit: bool,
    },
    /// A document or audio file.
    File {
        credit: bool,
    },
    Other,
}

struct Spacing {
    padding: f64,
    flush_above: bool,
    flush_below: bool,
    raw_media: bool,
    credit: bool,
    pads_trailing_credit: bool,
}

fn block_spacing(block: Block) -> Spacing {
    let mut result = Spacing {
        padding: 4.0,
        flush_above: false,
        flush_below: false,
        raw_media: false,
        credit: false,
        pads_trailing_credit: false,
    };
    let media = |result: &mut Spacing, credit: bool, raw: bool, pads: bool| {
        result.flush_above = true;
        result.flush_below = !credit;
        result.raw_media = raw && !credit;
        result.credit = credit;
        result.pads_trailing_credit = pads && credit;
    };
    match block {
        Block::Anchor => {
            result.padding = 0.0;
            result.flush_above = true;
            result.flush_below = true;
        }
        Block::Cover | Block::ChannelBanner => result.flush_above = true,
        Block::RelatedArticles => result.flush_below = true,
        Block::Heading => result.padding = 8.0,
        Block::Media { credit } => media(&mut result, credit, true, true),
        Block::Map { credit } => media(&mut result, credit, true, false),
        Block::File { credit } => media(&mut result, credit, false, true),
        _ => {}
    }
    result
}

/// The gap between two blocks inside one item of a list, as on iOS: what both blocks add, without
/// the base gap. The first block of an item starts at its top.
pub fn item_spacing(upper: Option<Block>, lower: Option<Block>) -> f64 {
    let (Some(upper), Some(lower)) = (upper, lower) else {
        return 0.0;
    };
    if upper == Block::Unsupported || lower == Block::Unsupported {
        return 4.0;
    }
    let above = block_spacing(upper);
    let below = block_spacing(lower);
    if above.raw_media && below.raw_media {
        return 1.0;
    }
    above.padding + if above.credit { 2.0 } else { 0.0 } + below.padding
}

/// The gap between two blocks; `None` is the edge of the page.
pub fn spacing(upper: Option<Block>, lower: Option<Block>) -> f64 {
    use Block::{ButtonRow, Details, Heading, List, Paragraph, Thinking, Unsupported};
    match (upper, lower) {
        (Some(upper), Some(lower)) => {
            if upper == Unsupported || lower == Unsupported {
                return 4.0;
            }
            let above = block_spacing(upper);
            let below = block_spacing(lower);
            if above.raw_media && below.raw_media {
                return 1.0;
            }
            let above_padding = above.padding + if above.credit { 2.0 } else { 0.0 };
            let padding = above_padding + below.padding;
            match (upper, lower) {
                (Heading, Heading) => above_padding,
                (ButtonRow, ButtonRow)
                | (List, List | Paragraph)
                | (Paragraph, List)
                | (Heading, Paragraph | Thinking | List)
                | (Details, Details) => padding,
                (Paragraph, Paragraph) => 1.0,
                (Paragraph, _) if below.raw_media => max(1.0, padding + 1.0),
                (_, Paragraph | Thinking | List) if above.raw_media => max(1.0, padding + 1.0),
                (Details, _) => above_padding + 4.0 + below.padding,
                _ => above_padding + 8.0 + below.padding,
            }
        }
        (None, Some(block)) | (Some(block), None) => {
            let spacing = block_spacing(block);
            let leading = upper.is_none();
            if matches!(block, Paragraph | Thinking) || !leading && spacing.pads_trailing_credit {
                return spacing.padding + 2.0;
            }
            let flush = if leading { spacing.flush_above } else { spacing.flush_below };
            if flush { 0.0 } else { spacing.padding }
        }
        (None, None) => 0.0,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn media_fits_without_stretching_or_upscaling() {
        for (natural, expected) in [
            ([1080.0, 2400.0], [144.0, 320.0]),
            ([1920.0, 1080.0], [320.0, 180.0]),
            ([800.0, 800.0], [320.0, 320.0]),
            ([90.0, 120.0], [90.0, 120.0]),
            ([0.0, 0.0], [320.0, 0.0]),
        ] {
            assert_eq!(fitted(natural, 320.0, Some(320.0)), expected);
        }
        assert_eq!(fitted([2000.0, 8000.0], 1500.0, Some(1000.0)), [250.0, 1000.0]);
    }

    #[test]
    fn media_starts_at_the_chat_inset_or_centers_in_the_reader() {
        let x = media_origin(0.0, 320.0, 120.0, 0.0, true);
        assert_eq!(x, 0.0);
        assert_eq!(x + 120.0, 120.0);
        assert_eq!(media_origin(0.0, 320.0, 120.0, 0.0, false), 100.0);
        assert_eq!(media_origin(0.0, 340.0, 340.0, 10.0, true), -10.0);
        for (compact, x) in [(true, 5.0), (false, 93.0)] {
            let size = fitted([1080.0, 2400.0], 320.0, Some(320.0));
            assert_eq!(size, [144.0, 320.0]);
            assert_eq!(media_origin(5.0, 320.0, size[0], 0.0, compact), x);
            for bleed in [0.0, 10.0] {
                let (frame, corner) = media_frame([1080.0, 2400.0], 320.0, 5.0, bleed, true, compact, 8.0);
                assert_eq!(frame, Frame { x, y: 0.0, width: 144.0, height: 320.0 });
                assert_eq!(corner, 8.0);
            }
        }
    }

    #[test]
    fn media_keeps_bleed_only_when_it_fills_the_width() {
        let frame = |size| media_frame(size, 320.0, 0.0, 10.0, true, false, 8.0);
        assert_eq!(frame([340.0, 300.0]), (Frame { x: -10.0, y: 0.0, width: 340.0, height: 300.0 }, 0.0));
        assert_eq!(frame([330.0, 165.0]), (Frame { x: 0.0, y: 0.0, width: 320.0, height: 160.0 }, 8.0));
        assert_eq!(frame([120.0, 80.0]), (Frame { x: 100.0, y: 0.0, width: 120.0, height: 80.0 }, 8.0));
    }
}
