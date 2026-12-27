use super::budget::Mode;
use super::canvas::{Area, Sheet, Sheets};
use super::painter::{Painter, Spot};
use super::words::Name;

const MOST_VEILS: usize = 16;
const MOST_QUESTIONS: usize = 64;

#[derive(PartialEq)]
struct Key {
    target: usize,
    is_clip: bool,
    mode: Mode,
    depth: usize,
    veil: usize,
    matrix: [u64; 6],
    view: [u32; 2],
    font_size: u32,
}

struct Veil {
    key: Key,
    window: Area,
    number: usize,
    asked: Vec<usize>,
    sheets: Sheets,
    spent: [u128; 3],
}

#[derive(Default)]
pub(super) struct Kept {
    veils: Vec<Veil>,
    asked: Vec<usize>,
    depth: usize,
    pub paints_aside: bool,
}

impl Kept {
    pub fn count(&self) -> usize {
        self.asked.len()
    }

    pub fn forget(&mut self, count: usize) {
        self.asked.truncate(count);
    }

    pub fn asks(&mut self, index: usize) {
        if self.depth > 0 {
            self.asked.push(index);
        }
    }
}

impl<'a> Painter<'a> {
    fn key(&self, target: usize, user: &Spot<'a>, is_clip: bool) -> Option<Key> {
        let is =
            |name, word: &[u8]| self.tree.attribute(target, name).is_some_and(|value| value.eq_ignore_ascii_case(word));
        let follows_the_box = if is_clip {
            is(Name::ClipPathUnits, b"objectBoundingBox")
        } else {
            is(Name::MaskContentUnits, b"objectBoundingBox") || !is(Name::MaskUnits, b"userSpaceOnUse")
        };
        let matrix = [user.matrix.across, user.matrix.down, user.matrix.origin];
        (!follows_the_box).then(|| Key {
            target,
            is_clip,
            mode: self.canvas.budget.mode(),
            depth: user.depth,
            veil: user.veil.as_ref().map_or(0, |veil| veil.number()),
            matrix: std::array::from_fn(|index| matrix[index / 2][index % 2].to_bits()),
            view: user.view.map(f32::to_bits),
            font_size: if is_clip { 0 } else { user.look.font_size.to_bits() },
        })
    }

    fn veil_again(&mut self, key: &Key, user: &Spot<'a>) -> Option<Sheet> {
        let veil = self.kept.veils.iter().find(|veil| veil.key == *key)?;
        if !veil.window.holds(self.canvas.window) {
            self.canvas.window = Area::ALL;
            return None;
        }
        let sheets = self.canvas.sheets();
        let has_sheets = sheets.layers >= veil.sheets.layers && sheets.veils >= veil.sheets.veils;
        if !has_sheets || veil.asked.iter().any(|index| self.is_above(user, *index)) {
            return None;
        }
        let sheet = self.canvas.veil_again(veil.number)?;
        if !self.canvas.budget.spend_again(veil.spent) {
            self.canvas.release(sheet);
            return None;
        }
        if self.kept.depth > 0 {
            self.kept.asked.extend_from_slice(&veil.asked);
        }
        Some(sheet)
    }

    pub(super) fn mask(&mut self, target: usize, user: &Spot<'a>, is_clip: bool) -> Option<Sheet> {
        let window = self.canvas.window;
        let sheet = self.mask_within(target, user, is_clip);
        self.canvas.window = window;
        sheet
    }

    fn mask_within(&mut self, target: usize, user: &Spot<'a>, is_clip: bool) -> Option<Sheet> {
        let Some(key) = self.key(target, user, is_clip) else {
            return self.draw_mask(target, user, is_clip);
        };
        if let Some(sheet) = self.veil_again(&key, user) {
            return Some(sheet);
        }
        let (before, sheets, first) = (self.canvas.budget.state(), self.canvas.sheets(), self.kept.asked.len());
        let painted_aside = std::mem::take(&mut self.kept.paints_aside);
        self.kept.depth += 1;
        let sheet = self.draw_mask(target, user, is_clip);
        self.kept.depth -= 1;
        let paints_aside = self.kept.paints_aside;
        self.kept.paints_aside |= painted_aside;
        let asked = &self.kept.asked[first..];
        let is_steady = !paints_aside
            && self.canvas.sheets().made == sheets.made
            && asked.len() <= MOST_QUESTIONS
            && !asked.iter().any(|index| self.is_above(user, *index));
        if let (true, Some(sheet), Some(spent)) = (is_steady, &sheet, self.canvas.budget.spent_since(before)) {
            let veil =
                Veil { key, window: self.canvas.window, number: sheet.number(), asked: asked.to_vec(), sheets, spent };
            self.kept.veils.retain(|kept| kept.key != veil.key);
            if self.kept.veils.len() == MOST_VEILS {
                self.kept.veils.remove(0);
            }
            self.kept.veils.push(veil);
        }
        if self.kept.depth == 0 {
            self.kept.asked.clear();
        }
        sheet
    }
}
