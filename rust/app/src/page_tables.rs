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

pub fn column_widths(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    run_column_widths(input, output).is_some()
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
    if mode_raw == 0.0 || mode_raw == 1.0 {
        let mode = if mode_raw == 0.0 { Mode::Reader } else { Mode::RichMessage };
        let widths_end = 24usize.checked_add(width_count.checked_mul(8)?)?;
        let expected = widths_end.checked_add(cell_count.checked_mul(8)?)?;
        if input.len() != expected {
            return None;
        }
        let out_needed = 8usize.checked_add(cell_count.checked_mul(40)?)?;
        if output.len() < out_needed {
            return None;
        }
        let widths: Vec<f64> = input[24..widths_end].chunks_exact(8).map(read_f64).collect();
        let heights: Vec<Option<f64>> = input[widths_end..]
            .chunks_exact(8)
            .map(|c| {
                let h = read_f64(c);
                (!h.is_nan()).then_some(h)
            })
            .collect();
        let laid = table.layout(&widths, &heights, border, mode)?;
        if laid.frames.len() != cell_count {
            return None;
        }
        write_f64(&mut output[0..8], laid.height);
        for (i, frame) in laid.frames.iter().enumerate() {
            let base = 8 + i * 40;
            write_f64(&mut output[base..base + 8], frame.cell as f64);
            write_f64(&mut output[base + 8..base + 16], frame.x);
            write_f64(&mut output[base + 16..base + 24], frame.y);
            write_f64(&mut output[base + 24..base + 32], frame.width);
            write_f64(&mut output[base + 32..base + 40], frame.height);
        }
        return Some(());
    }
    if mode_raw != 2.0 || input.len() < 40 {
        return None;
    }
    let total_width = read_f64(&input[24..32]);
    let rtl = read_f64(&input[32..40]) != 0.0;
    let widths_end = 40usize.checked_add(width_count.checked_mul(8)?)?;
    let specs_end = widths_end.checked_add(cell_count.checked_mul(72)?)?;
    if input.len() < specs_end {
        return None;
    }
    let out_needed = 8usize.checked_add(cell_count.checked_mul(72)?)?;
    if output.len() < out_needed {
        return None;
    }
    let widths: Vec<f64> = input[40..widths_end].chunks_exact(8).map(read_f64).collect();
    let images: Vec<f64> = input[specs_end..].chunks_exact(8).map(read_f64).collect();
    let mut heights = Vec::with_capacity(cell_count);
    let mut cell_texts = Vec::with_capacity(cell_count);
    for chunk in input[widths_end..specs_end].chunks_exact(72) {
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
        heights.push(cell_height(has_text.then_some(text_h), img_slice));
        cell_texts.push(has_text.then_some(CellText {
            y: text_y,
            height: text_h,
            alignment,
            ascent,
            descent,
            spacing_factor,
        }));
    }
    let laid = table.layout(&widths, &heights, border, Mode::Reader)?;
    if laid.frames.len() != cell_count {
        return None;
    }
    write_f64(&mut output[0..8], laid.height);
    for (i, frame) in laid.frames.iter().enumerate() {
        let aligned = align(frame, total_width, rtl, cell_texts[frame.cell].as_ref());
        let base = 8 + i * 72;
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
        if !text.ends_with("state: 0 }") {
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
        assert!(answer_id(place(0, &req[..req.len() - 4])).is_none());
    }
}
