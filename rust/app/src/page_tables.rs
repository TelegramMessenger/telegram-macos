use loom_bridge::{LoomBridgeAnswer, find, keep};
use std::ops::Range;
use telegram_page_tables::{
    Cell, Mode, Table,
    reader::{CellText, Vertical, Width, align, cell_height, column_widths as reader_column_widths},
};

fn read_i32(bytes: &[u8]) -> i32 {
    let chunk: [u8; 4] = bytes.try_into().unwrap();
    i32::from_le_bytes(chunk)
}

fn read_f64(bytes: &[u8]) -> f64 {
    let chunk: [u8; 8] = bytes.try_into().unwrap();
    f64::from_le_bytes(chunk)
}

fn write_u32(out: &mut [u8], value: u32) {
    out.copy_from_slice(&value.to_le_bytes());
}

fn write_f64(out: &mut [u8], value: f64) {
    out.copy_from_slice(&value.to_le_bytes());
}

fn f64_to_usize(value: f64) -> Option<usize> {
    if !value.is_finite() || value < 0.0 || value.fract() != 0.0 || value > (usize::MAX as f64) {
        return None;
    }
    Some(value as usize)
}

pub fn place(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |table: &Table| table.column_count(),
        || {
            if input.len() < 4 || input.len() % 4 != 0 {
                return None;
            }
            let row_count = usize::try_from(read_i32(&input[0..4])).ok()?;
            let rows_end = 4usize.checked_add(row_count.checked_mul(4)?)?;
            if input.len() < rows_end {
                return None;
            }
            let mut row_lengths = Vec::with_capacity(row_count);
            for chunk in input[4..rows_end].chunks_exact(4) {
                row_lengths.push(usize::try_from(read_i32(chunk)).ok()?);
            }
            let rest = &input[rows_end..];
            if rest.len() % 8 != 0 {
                return None;
            }
            let mut cell_specs = Vec::with_capacity(rest.len() / 8);
            for chunk in rest.chunks_exact(8) {
                cell_specs.push(Cell {
                    colspan: read_i32(&chunk[0..4]),
                    rowspan: read_i32(&chunk[4..8]),
                });
            }
            Table::place(&row_lengths, &cell_specs)
        },
    )
}

fn run_cells(id: u64, input: &[u8], output: &mut [u8]) -> Option<()> {
    if !input.is_empty() {
        return None;
    }
    let table = find::<Table>(id)?;
    let placed = table.cells();
    let needed = placed.len().checked_mul(16)?;
    if output.len() < needed {
        return None;
    }
    for (i, p) in placed.iter().enumerate() {
        let base = i * 16;
        write_u32(&mut output[base..base + 4], u32::try_from(p.rows.start).ok()?);
        write_u32(&mut output[base + 4..base + 8], u32::try_from(p.rows.end).ok()?);
        write_u32(&mut output[base + 8..base + 12], u32::try_from(p.columns.start).ok()?);
        write_u32(&mut output[base + 12..base + 16], u32::try_from(p.columns.end).ok()?);
    }
    Some(())
}

pub fn cells(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    run_cells(id, input, output).is_some()
}

fn run_column_widths(input: &[u8], output: &mut [u8]) -> Option<()> {
    if input.len() < 40 || input.len() % 8 != 0 {
        return None;
    }
    let col_count = f64_to_usize(read_f64(&input[0..8]))?;
    let width = read_f64(&input[8..16]);
    let border = read_f64(&input[16..24]);
    let cell_count = f64_to_usize(read_f64(&input[24..32]))?;
    let span_count = f64_to_usize(read_f64(&input[32..40]))?;
    let cells_end = 40usize.checked_add(cell_count.checked_mul(24)?)?;
    let expected = cells_end.checked_add(span_count.checked_mul(32)?)?;
    if input.len() != expected {
        return None;
    }
    let out_needed = col_count.checked_add(1)?.checked_mul(8)?;
    if output.len() < out_needed {
        return None;
    }
    let mut single = Vec::with_capacity(cell_count);
    for chunk in input[40..cells_end].chunks_exact(24) {
        single.push((
            f64_to_usize(read_f64(&chunk[0..8]))?,
            Width {
                minimum: read_f64(&chunk[8..16]),
                preferred: read_f64(&chunk[16..24]),
            },
        ));
    }
    let mut spans: Vec<(Range<usize>, Width)> = Vec::with_capacity(span_count);
    for chunk in input[cells_end..].chunks_exact(32) {
        let lo = f64_to_usize(read_f64(&chunk[0..8]))?;
        let hi = f64_to_usize(read_f64(&chunk[8..16]))?;
        if lo > hi {
            return None;
        }
        spans.push((
            lo..hi,
            Width {
                minimum: read_f64(&chunk[16..24]),
                preferred: read_f64(&chunk[24..32]),
            },
        ));
    }
    let mut cols = vec![0.0f64; col_count];
    let total = reader_column_widths(&mut cols, &single, &spans, width, border)?;
    write_f64(&mut output[0..8], total);
    for (i, &w) in cols.iter().enumerate() {
        write_f64(&mut output[8 + i * 8..16 + i * 8], w);
    }
    Some(())
}

fn placed_widths(table: &Table, input: &[u8], output: &mut [u8]) -> Option<()> {
    let count = table.column_count();
    if input.len() != 24 + table.cells().len() * 16 || output.len() != (count + 1) * 8 {
        return None;
    }
    let width = read_f64(&input[..8]);
    let border = read_f64(&input[8..16]);
    let empty = read_f64(&input[16..24]);
    if !(0.0..=1.0).contains(&border) || border.fract() != 0.0 || !(0.0..=4294967296.0).contains(&width) {
        return None;
    }
    let mut cols = vec![0.0; count];
    let mut single = Vec::new();
    let mut spans: Vec<(Range<usize>, Width)> = Vec::new();
    let mut indices = std::collections::BTreeMap::new();
    let mut rich = Vec::new();
    for (p, pair) in table.cells().iter().zip(input[24..].chunks_exact(16)) {
        let minimum = read_f64(&pair[..8]);
        let preferred = read_f64(&pair[8..]);
        if !(0.0..=preferred).contains(&minimum) || !preferred.is_finite() {
            return None;
        }
        if empty != 0.0 {
            if minimum != 0.0 {
                rich.push(telegram_rich_rows::TableCell {
                    row: p.rows.start,
                    columns: p.columns.clone(),
                    minimum: i64::try_from(f64_to_usize(minimum)?).ok()?,
                    preferred: i64::try_from(f64_to_usize(preferred)?).ok()?,
                });
            }
        } else if p.columns.len() > 1 {
            let index = *indices.entry((p.columns.start, p.columns.end)).or_insert_with(|| {
                spans.push((p.columns.clone(), Width { minimum, preferred }));
                spans.len() - 1
            });
            let w = &mut spans[index].1;
            w.minimum = w.minimum.max(minimum);
            w.preferred = w.preferred.max(preferred);
        } else {
            single.push((p.columns.start, Width { minimum, preferred }));
        }
    }
    let total = if empty == 0.0 {
        reader_column_widths(&mut cols, &single, &spans, width, border)?
    } else {
        let empty = i64::try_from(f64_to_usize(empty)?).ok()?;
        let widths = telegram_rich_rows::column_widths(&rich, count, empty, width.floor() as i64, border as i64)?;
        for (col, value) in cols.iter_mut().zip(widths) {
            *col = value as f64 + border;
        }
        border + cols.iter().sum::<f64>()
    };
    for (out, value) in output.chunks_exact_mut(8).zip(std::iter::once(total).chain(cols)) {
        write_f64(out, value);
    }
    Some(())
}

pub fn column_widths(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if id == 0 {
        run_column_widths(input, output).is_some()
    } else {
        find::<Table>(id).is_some_and(|table| placed_widths(&table, input, output).is_some())
    }
}

fn run_layout(id: u64, input: &[u8], output: &mut [u8]) -> Option<()> {
    if input.len() < 24 || input.len() % 8 != 0 {
        return None;
    }
    let table = find::<Table>(id)?;
    let cell_count = table.cells().len();
    let mode_raw = read_f64(&input[0..8]);
    let border = read_f64(&input[8..16]);
    let width_count = f64_to_usize(read_f64(&input[16..24]))?;
    if mode_raw == 0.0 || mode_raw == 1.0 || mode_raw == 6.0 {
        let mode = if mode_raw == 0.0 { Mode::Reader } else { Mode::RichMessage };
        let widths_end = 24usize.checked_add(width_count.checked_mul(8)?)?;
        let aligned = mode_raw == 6.0;
        let fields = if aligned { 6 } else { 1 };
        let stride = if aligned { 80 } else { 40 };
        let expected = widths_end.checked_add(cell_count.checked_mul(fields * 8)?)?;
        if input.len() != expected {
            return None;
        }
        let out_needed = 8usize.checked_add(cell_count.checked_mul(stride)?)?;
        if output.len() < out_needed {
            return None;
        }
        let widths: Vec<f64> = input[24..widths_end].chunks_exact(8).map(read_f64).collect();
        let cells = &input[widths_end..];
        let heights: Vec<Option<f64>> = cells.chunks_exact(fields * 8).map(|c| {
            let h = read_f64(&c[..8]);
            if h.is_nan() { None } else if aligned { Some(h.ceil() + 2.0 * read_f64(&c[24..32])) } else { Some(h) }
        }).collect();
        let laid = table.layout(&widths, &heights, border, mode)?;
        if laid.frames.len() != cell_count {
            return None;
        }
        write_f64(&mut output[0..8], laid.height);
        for (i, frame) in laid.frames.iter().enumerate() {
            let base = 8 + i * stride;
            if aligned {
                let c = cells.get(frame.cell * 48..)?.get(..48)?;
                let spec = std::array::from_fn(|j| read_f64(&c[j * 8..j * 8 + 8]));
                let placement = table.cells().get(frame.cell)?;
                let geometry = frame.rich_content(border, placement.rows.start, spec)?;
                for (chunk, value) in output[base + 40..base + stride].chunks_exact_mut(8).zip(geometry) {
                    write_f64(chunk, value);
                }
            }
            write_f64(&mut output[base..base + 8], frame.cell as f64);
            write_f64(&mut output[base + 8..base + 16], frame.x);
            write_f64(&mut output[base + 16..base + 24], frame.y);
            write_f64(&mut output[base + 24..base + 32], frame.width);
            write_f64(&mut output[base + 32..base + 40], frame.height);
        }
        return Some(());
    }
    let insets = match mode_raw {
        2.0 | 5.0 => None,
        3.0 => Some((12.0, 14.0)),
        4.0 => Some((6.0, 7.0)),
        _ => return None,
    };
    if input.len() < 40 || width_count != table.column_count() {
        return None;
    }
    let total_width = read_f64(&input[24..32]);
    let rtl = read_f64(&input[32..40]) != 0.0;
    let widths_end = 40usize.checked_add(width_count.checked_mul(8)?)?;
    let stride = if mode_raw == 2.0 { 72 } else { 80 };
    let specs_end = widths_end.checked_add(cell_count.checked_mul(stride)?)?;
    if input.len() < specs_end {
        return None;
    }
    let out_needed = 8usize.checked_add(cell_count.checked_mul(stride)?)?;
    if output.len() < out_needed {
        return None;
    }
    let widths: Vec<f64> = input[40..widths_end].chunks_exact(8).map(read_f64).collect();
    let images: Vec<f64> = input[specs_end..].chunks_exact(8).map(read_f64).collect();
    let mut heights = Vec::with_capacity(cell_count);
    let mut cell_texts = Vec::with_capacity(cell_count);
    let mut flags = Vec::new();
    let mode = if insets.is_some() { Mode::RichMessage } else { Mode::Reader };
    for (index, chunk) in input[widths_end..specs_end].chunks_exact(stride).enumerate() {
        let has_text = read_f64(&chunk[0..8]) != 0.0;
        let text_y = read_f64(&chunk[8..16]);
        let text_h = read_f64(&chunk[16..24]);
        let align_raw = read_f64(&chunk[24..32]);
        let alignment = if align_raw == 0.0 {
            Vertical::Top
        } else if align_raw == 1.0 {
            Vertical::Middle
        } else if align_raw == 2.0 {
            Vertical::Bottom
        } else {
            return None;
        };
        let ascent = read_f64(&chunk[32..40]);
        let descent = read_f64(&chunk[40..48]);
        let spacing_factor = read_f64(&chunk[48..56]);
        let img_start = f64_to_usize(read_f64(&chunk[56..64]))?;
        let img_count = f64_to_usize(read_f64(&chunk[64..72]))?;
        let img_end = img_start.checked_add(img_count)?;
        let img_slice = images.get(img_start..img_end)?;
        if stride == 80 {
            let filled = match read_f64(&chunk[72..80]) {
                0.0 => false,
                1.0 => true,
                2.0 => table.cells()[index].rows.start.is_multiple_of(2),
                _ => return None,
            };
            flags.push(if mode == Mode::Reader && !has_text && img_slice.is_empty() {
                -1.0
            } else {
                f64::from(table.sides(index, rtl && mode == Mode::Reader, mode)? | (u8::from(filled) << 4))
            });
        }
        heights.push(if let Some((_, vertical)) = insets {
            if !img_slice.is_empty() || !text_h.is_finite() || text_h < 0.0 {
                return None;
            }
            has_text.then(|| text_h.ceil() + 2.0 * vertical)
        } else {
            cell_height(has_text.then_some(text_h), img_slice)
        });
        cell_texts.push(has_text.then_some(CellText {
            y: text_y,
            height: text_h,
            alignment,
            ascent,
            descent,
            spacing_factor,
        }));
    }
    let laid = table.layout(&widths, &heights, border, mode)?;
    if laid.frames.len() != cell_count {
        return None;
    }
    write_f64(&mut output[0..8], laid.height);
    for (i, frame) in laid.frames.iter().enumerate() {
        let text = cell_texts[frame.cell].as_ref();
        let mut aligned = align(frame, total_width, rtl, text);
        if let Some((horizontal, vertical)) = insets {
            aligned.frame.x = frame.x;
            aligned.text_width = (frame.width - border - 2.0 * horizontal).max(0.0);
            aligned.baseline_shift = 0.0;
            if let Some(text) = text {
                let space = frame.height - text.height;
                aligned.text_y = match text.alignment {
                    Vertical::Top => vertical,
                    Vertical::Middle => vertical.max(space / 2.0),
                    Vertical::Bottom => vertical.max(space - vertical),
                };
            }
        }
        let base = 8 + i * stride;
        if stride == 80 {
            write_f64(&mut output[base + 72..base + 80], flags[frame.cell]);
        }
        write_f64(&mut output[base..base + 8], frame.cell as f64);
        write_f64(&mut output[base + 8..base + 16], aligned.frame.x);
        write_f64(&mut output[base + 16..base + 24], aligned.frame.y);
        write_f64(&mut output[base + 24..base + 32], aligned.frame.width);
        write_f64(&mut output[base + 32..base + 40], aligned.frame.height);
        write_f64(&mut output[base + 40..base + 48], aligned.text_width);
        write_f64(&mut output[base + 48..base + 56], aligned.text_y);
        write_f64(&mut output[base + 56..base + 64], aligned.line_height);
        write_f64(&mut output[base + 64..base + 72], aligned.baseline_shift);
    }
    Some(())
}

pub fn layout(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    run_layout(id, input, output).is_some()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn answer_id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        if answer.state != 0 {
            return None;
        }
        text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()
    }

    fn pack_i32(vals: &[i32]) -> Vec<u8> {
        let mut out = Vec::with_capacity(vals.len() * 4);
        for &v in vals {
            out.extend_from_slice(&v.to_le_bytes());
        }
        out
    }

    fn pack_f64(vals: &[f64]) -> Vec<u8> {
        let mut out = Vec::with_capacity(vals.len() * 8);
        for &v in vals {
            out.extend_from_slice(&v.to_le_bytes());
        }
        out
    }

    #[test]
    fn preview_columns_scroll_and_span_and_align_without_losing_the_reader_widths() {
        let req = pack_i32(&[2, 1, 2, 2, 1, 1, 1, 1, 1]);
        let id = answer_id(place(0, &req)).unwrap();
        let mut output = [0; 24];
        let widths = pack_f64(&[120., 1., 18., 84., 120., 96., 120., 96., 160.]);
        assert!(column_widths(id, &widths, &mut output));
        let sizes = output.chunks_exact(8).map(read_f64).collect::<Vec<_>>();
        assert_eq!(sizes, [195., 97., 97.]);
        for end in 0..widths.len() {
            assert!(!column_widths(id, &widths[..end], &mut output));
        }
        let mut input = vec![4., 1., 2., sizes[0], 0., sizes[1], sizes[2]];
        for (height, alignment) in [(16., 0.), (40., 1.), (10., 2.)] {
            input.extend([1., 0., height, alignment, 12., -3., 1., 0., 0., 2.]);
        }
        let mut layout_bytes = [0; 8 + 3 * 80];
        assert!(layout(id, &pack_f64(&input), &mut layout_bytes));
        let fields = layout_bytes.chunks_exact(8).map(read_f64).collect::<Vec<_>>();
        assert_eq!(fields[4], 194.);
        assert_eq!(fields[6], 181.);
        assert_eq!(fields[7], 7.);
        assert_eq!(fields[10], 23.);
        assert_eq!(fields[20], 10.);
        assert_eq!(fields[27], fields[25] - 17.);
        assert_eq!(fields[30], 12.);
        input[0] = 3.;
        assert!(layout(id, &pack_f64(&input), &mut layout_bytes));
        assert_eq!(read_f64(&layout_bytes[56..64]), 14.);
        input[0] = 5.;
        input[4] = 1.;
        assert!(layout(id, &pack_f64(&input), &mut layout_bytes));
        let fields = layout_bytes.chunks_exact(8).map(read_f64).collect::<Vec<_>>();
        assert_eq!(fields[20], 12.);
        assert_eq!(fields[30], 10.);
        let reader = pack_f64(&[220., 1., 0., 84., 120., 96., 120., 96., 160.]);
        assert!(column_widths(id, &reader, &mut output));
        let mut legacy = [0; 24];
        let request = pack_f64(&[2., 220., 1., 2., 1., 0., 96., 120., 1., 96., 160., 0., 2., 84., 120.]);
        assert!(column_widths(0, &request, &mut legacy));
        assert_eq!(output, legacy);
    }

    #[test]
    fn places_widths_and_lays_out_and_refuses_malformed() {
        let req = pack_i32(&[2, 2, 1, 1, 2, 1, 1, 1, 1]);
        let id = answer_id(place(0, &req)).unwrap();
        let mut cell_out = vec![0u8; 3 * 16];
        assert!(cells(id, &[], &mut cell_out));
        assert_eq!(u32::from_le_bytes(cell_out[0..4].try_into().unwrap()), 0);
        assert_eq!(u32::from_le_bytes(cell_out[4..8].try_into().unwrap()), 2);
        assert_eq!(u32::from_le_bytes(cell_out[40..44].try_into().unwrap()), 1);

        let wreq = pack_f64(&[2.0, 200.0, 1.0, 2.0, 0.0, 0.0, 30.0, 80.0, 1.0, 40.0, 90.0]);
        let mut wout = vec![0u8; 24];
        assert!(column_widths(0, &wreq, &mut wout));
        assert_eq!(read_f64(&wout[0..8]), 200.0);

        let lreq = pack_f64(&[0.0, 2.0, 2.0, 30.0, 50.0, 100.0, 20.0, 20.0]);
        let mut lout = vec![0u8; 8 + 3 * 40];
        assert!(layout(id, &lreq, &mut lout));
        assert_eq!(read_f64(&lout[0..8]), 102.0);
        assert!(!layout(id, &lreq[..lreq.len() - 8], &mut lout));
        let mut rich = vec![6., 1., 2., 30., 50.];
        rich.extend([10.5, 15., 6., 7., 1., 2.].repeat(3));
        let mut out = vec![0; 8 + 3 * 80];
        assert!(layout(id, &pack_f64(&rich), &mut out));
        assert_eq!(read_f64(&out[8..16]), 1.0);
        assert_eq!(read_f64(&out[48..56]), 18.0);
        assert!(!layout(id, &pack_f64(&rich), &mut lout));
        rich.pop();
        assert!(!layout(id, &pack_f64(&rich), &mut out));
        assert!(answer_id(place(0, &req[..req.len() - 4])).is_none());
    }
}
