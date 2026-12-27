#[path = "../tests/common/mod.rs"]
mod common;

use common::Case;
use std::io::{BufWriter, Write, stdout};

fn main() {
    let mut output = BufWriter::new(stdout());
    let mut put = |name: &str, kind: usize, first: usize, second: usize, bytes: &[u8]| {
        for value in [name.len(), kind, first.min(i64::MAX as usize), second, bytes.len()] {
            output.write_all(&(value as u64).to_le_bytes()).expect("written");
        }
        output.write_all(name.as_bytes()).expect("written");
        output.write_all(bytes).expect("written");
    };
    common::visit(|name, case| match case {
        Case::Read { bytes, maximum_pixels } => put(name, 0, maximum_pixels, 0, &bytes),
        Case::Write { width, height, pixels } => put(name, 1, width, height, &pixels),
    });
}
