use super::*;
use telegram_characters::{cluster_end, is_same};

const EDITS: usize = 64;
const EDIT_BYTES: usize = 16 << 10;

#[derive(Debug, PartialEq, Eq)]
pub struct Edit<'a> {
    pub offset: usize,
    pub old: &'a str,
    pub new: &'a str,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Diagnostic<'a> {
    pub is_error: bool,
    pub file: &'a str,
    pub line: usize,
    pub column: usize,
    pub message: &'a str,
    pub fix: Option<Vec<Edit<'a>>>,
}

pub fn bounded(message: &str) -> &str {
    &message[..message.floor_char_boundary(MESSAGE.min(message.len()))]
}

fn fits(edits: &[Edit]) -> bool {
    edits.len() <= EDITS
        && edits
            .iter()
            .try_fold(EDIT_BYTES, |remaining, e| remaining.checked_sub(e.old.len())?.checked_sub(e.new.len()))
            .is_some()
}

impl<'a> Diagnostic<'a> {
    pub(crate) fn read(input: &mut Reader<'a>) -> Result<Self> {
        let is_error = input.bool().ok_or(Refusal::Tag)?;
        let file = input.string(PATH).ok_or(Refusal::Malformed)?;
        let line = number(input, MODULE)?;
        let column = number(input, MODULE)?;
        let message = input.string(MESSAGE).ok_or(Refusal::Malformed)?;
        let fix = if input.bool().ok_or(Refusal::Tag)? {
            let edits = array(input, EDITS, 12, |input| {
                Ok(Edit {
                    offset: number(input, SOURCE)?,
                    old: input.string(EDIT_BYTES).ok_or(Refusal::Malformed)?,
                    new: input.string(EDIT_BYTES).ok_or(Refusal::Malformed)?,
                })
            })?;
            fits(&edits).then_some(edits)
        } else {
            None
        };
        Ok(Self { is_error, file, line, column, message, fix })
    }

    pub(crate) fn write(&self, out: &mut Writer) -> Result<()> {
        out.byte(self.is_error as u8);
        put(out, self.file.as_bytes(), PATH)?;
        out.word32(self.line.min(MODULE) as u32);
        out.word32(self.column.min(MODULE) as u32);
        put(out, bounded(self.message).as_bytes(), MESSAGE)?;
        let fix = self.fix.as_deref().filter(|edits| fits(edits));
        out.byte(fix.is_some() as u8);
        if let Some(edits) = fix {
            out.word32(edits.len() as u32);
            for edit in edits {
                limit(edit.offset, SOURCE)?;
                out.word32(edit.offset as u32);
                put(out, edit.old.as_bytes(), EDIT_BYTES)?;
                put(out, edit.new.as_bytes(), EDIT_BYTES)?;
            }
        }
        Ok(())
    }
}

pub fn located(rows: &[Diagnostic], source: &str, file: &str) -> Vec<usize> {
    if rows.is_empty() {
        return Vec::new();
    }
    let mut lines = vec![1];
    let mut pos = 0;
    while pos < source.len() {
        let end = cluster_end(source, pos);
        if matches!(&source[pos..end], "\n" | "\r\n") {
            lines.push(1);
        } else if let Some(column) = lines.last_mut() {
            *column += 1;
        }
        pos = end;
    }
    rows.iter()
        .enumerate()
        .filter_map(|(index, row)| {
            let keep = if row.line == 0 || row.column == 0 {
                row.line == row.column
            } else {
                !is_same(row.file, file) || lines.get(row.line - 1).is_some_and(|&n| row.column <= n)
            };
            keep.then_some(index)
        })
        .collect()
}
