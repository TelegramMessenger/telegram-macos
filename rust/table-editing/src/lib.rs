#![forbid(unsafe_code)]

mod map;

use std::sync::Arc;

pub use map::{Anchor, Rect, TableMap};

#[derive(Clone, Debug, PartialEq)]
pub struct Cell<Id, Block, Style> {
    pub id: Id,
    pub blocks: Arc<[Block]>,
    pub style: Style,
    pub is_header: bool,
    pub colspan: i64,
    pub rowspan: i64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Row<Id, Block, Style> {
    pub id: Id,
    pub height: Option<f64>,
    pub cells: Vec<Cell<Id, Block, Style>>,
}

impl<Id, Block, Style> Row<Id, Block, Style> {
    pub fn is_header(&self) -> bool {
        !self.cells.is_empty() && self.cells.iter().all(|cell| cell.is_header)
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Table<Id, Block, Style> {
    pub columns: Vec<f64>,
    pub rows: Vec<Row<Id, Block, Style>>,
}

pub trait Editor {
    type Id: Clone + PartialEq;
    type Block: Clone;
    type Style: Clone + Default;

    fn new_id(&mut self) -> Self::Id;
    fn paragraph(&mut self) -> Self::Block;
    fn is_filler(&self, block: &Self::Block) -> bool;
}

pub type EditorTable<E> = Table<<E as Editor>::Id, <E as Editor>::Block, <E as Editor>::Style>;

fn empty_cell<E: Editor>(editor: &mut E, is_header: bool) -> Cell<E::Id, E::Block, E::Style> {
    Cell {
        id: editor.new_id(),
        blocks: Arc::new([editor.paragraph()]),
        style: E::Style::default(),
        is_header,
        colspan: 1,
        rowspan: 1,
    }
}

impl<Id: Clone + PartialEq, Block: Clone, Style: Clone + Default> Table<Id, Block, Style> {
    fn location(&self, id: &Id) -> Option<(usize, usize)> {
        self.rows
            .iter()
            .enumerate()
            .find_map(|(row, cells)| Some((row, cells.cells.iter().position(|cell| cell.id == *id)?)))
    }

    fn cell_mut(&mut self, id: &Id) -> Option<&mut Cell<Id, Block, Style>> {
        let (row, index) = self.location(id)?;
        Some(&mut self.rows[row].cells[index])
    }

    pub fn insert_row<E>(&mut self, editor: &mut E, index: i64)
    where
        E: Editor<Id = Id, Block = Block, Style = Style>,
    {
        let at = index.clamp(0, self.rows.len() as i64) as usize;
        if at == self.rows.len() {
            let cells = self.columns.iter().map(|_| empty_cell(editor, false)).collect();
            self.rows.push(Row { id: editor.new_id(), height: None, cells });
            return;
        }
        let map = TableMap::new(self);
        for anchor in map.anchors() {
            if anchor.row < at
                && at < anchor.row + anchor.rowspan
                && let Some(cell) = self.cell_mut(&anchor.id)
            {
                cell.rowspan = cell.rowspan.saturating_add(1);
            }
        }
        let mut cells = Vec::new();
        for column in 0..self.columns.len() {
            if at >= map.rows() || map.anchor(at, column).is_some_and(|anchor| anchor.row == at) {
                cells.push(empty_cell(editor, false));
            }
        }
        let row = Row { id: editor.new_id(), height: None, cells };
        self.rows.insert(at, row);
    }

    pub fn remove_row(&mut self, index: usize) {
        if index >= self.rows.len() {
            return;
        }
        let map = TableMap::new(self);
        let strip = Rect { top: index as i64, left: 0, bottom: index as i64, right: map.columns() as i64 - 1 };
        let covering = map.cells_in(strip);
        for anchor in covering.iter().filter(|a| a.rowspan > 1 && a.row < index) {
            if let Some(cell) = self.cell_mut(&anchor.id) {
                cell.rowspan = cell.rowspan.saturating_sub(1);
            }
        }
        let mut moved = 0;
        for anchor in covering.iter().filter(|a| a.rowspan > 1 && a.row == index) {
            let Some((row, place)) = self.location(&anchor.id) else { continue };
            let mut cell = self.rows[row].cells.remove(place);
            cell.rowspan = cell.rowspan.saturating_sub(1);
            let cells = &mut self.rows[index + 1].cells;
            let at = map.declared_before(index + 1, anchor.column) + moved;
            cells.insert(at.min(cells.len()), cell);
            moved += 1;
        }
        self.rows.remove(index);
    }

    pub fn insert_column<E>(&mut self, editor: &mut E, index: i64, width: f64)
    where
        E: Editor<Id = Id, Block = Block, Style = Style>,
    {
        let map = TableMap::new(self);
        let at = index.clamp(0, self.columns.len() as i64) as usize;
        self.columns.insert(at, width);
        for anchor in map.anchors() {
            if anchor.column < at
                && at < anchor.column + anchor.colspan
                && let Some(cell) = self.cell_mut(&anchor.id)
            {
                cell.colspan = cell.colspan.saturating_add(1);
            }
        }
        for (number, row) in self.rows.iter_mut().enumerate() {
            let is_clean = at >= map.columns() || map.anchor(number, at).is_some_and(|anchor| anchor.column == at);
            if is_clean {
                let cell = empty_cell(editor, row.is_header());
                row.cells.insert(map.declared_before(number, at).min(row.cells.len()), cell);
            }
        }
    }

    pub fn remove_column(&mut self, index: usize) {
        if index >= self.columns.len() {
            return;
        }
        let map = TableMap::new(self);
        self.columns.remove(index);
        let strip = Rect { top: 0, left: index as i64, bottom: map.rows() as i64 - 1, right: index as i64 };
        for anchor in map.cells_in(strip) {
            let Some((row, place)) = self.location(&anchor.id) else { continue };
            if anchor.colspan > 1 {
                let cell = &mut self.rows[row].cells[place];
                cell.colspan = cell.colspan.saturating_sub(1);
            } else {
                self.rows[row].cells.remove(place);
            }
        }
    }

    pub fn remove_rows(&mut self, first: i64, last: i64) {
        if self.rows.iter().all(|row| row.cells.iter().all(|cell| cell.rowspan <= 1)) {
            let mut index = 0;
            self.rows.retain(|row| {
                let keep = !(first..=last).contains(&index) || row.is_header();
                index += 1;
                keep
            });
            return;
        }
        let is_victim = |row: &usize| (first..=last).contains(&(*row as i64)) && !self.rows[*row].is_header();
        let victims: Vec<usize> = (0..self.rows.len()).filter(is_victim).collect();
        for row in victims.into_iter().rev() {
            self.remove_row(row);
        }
    }

    pub fn remove_columns(&mut self, first: i64, last: i64) {
        for column in (0..self.columns.len()).rev() {
            if (first..=last).contains(&(column as i64)) {
                if self.columns.len() <= 1 {
                    break;
                }
                self.remove_column(column);
            }
        }
    }

    pub fn merge<E>(&mut self, editor: &mut E, rect: Rect)
    where
        E: Editor<Id = Id, Block = Block, Style = Style>,
    {
        let map = TableMap::new(self);
        let rect = map.expanded(rect);
        let collected = map.cells_in(rect);
        if collected.len() <= 1 {
            return;
        }
        let (Ok(top), Ok(left)) = (usize::try_from(rect.top), usize::try_from(rect.left)) else {
            return;
        };
        let Some(anchor) = map.anchor(top, left) else { return };
        let Some((row, place)) = self.location(&anchor.id) else { return };
        let mut blocks = self.rows[row].cells[place].blocks.to_vec();
        let fallback = match blocks.first() {
            Some(block) => block.clone(),
            None => editor.paragraph(),
        };
        let mut removed: Vec<(usize, usize)> = Vec::new();
        for other in collected.iter().filter(|other| other.id != anchor.id) {
            let Some((other_row, other_place)) = self.location(&other.id) else { continue };
            blocks.extend_from_slice(&self.rows[other_row].cells[other_place].blocks);
            removed.push((other_row, other_place));
        }
        blocks.retain(|block| !editor.is_filler(block));
        if blocks.is_empty() {
            blocks.push(fallback);
        }
        let cell = &mut self.rows[row].cells[place];
        cell.blocks = blocks.into();
        cell.colspan = rect.right.saturating_sub(rect.left).saturating_add(1);
        cell.rowspan = rect.bottom.saturating_sub(rect.top).saturating_add(1);
        removed.sort_unstable_by(|a, b| b.cmp(a));
        for (row, place) in removed {
            let cells = &mut self.rows[row].cells;
            if place < cells.len() {
                cells.remove(place);
            }
        }
    }

    pub fn split<E>(&mut self, editor: &mut E, row: usize, column: usize)
    where
        E: Editor<Id = Id, Block = Block, Style = Style>,
    {
        let map = TableMap::new(self);
        let Some(anchor) = map.anchor(row, column) else { return };
        if anchor.colspan <= 1 && anchor.rowspan <= 1 {
            return;
        }
        let Some((source, index)) = self.location(&anchor.id) else { return };
        let cell = &mut self.rows[source].cells[index];
        cell.colspan = 1;
        cell.rowspan = 1;
        if source == anchor.row && index == map.declared_before(source, anchor.column) && map.covers_each_slot_once() {
            for row in anchor.row..anchor.row + anchor.rowspan {
                let keep = usize::from(row == anchor.row);
                let at = map.declared_before(row, anchor.column) + keep;
                let fresh = (keep..anchor.colspan).map(|_| empty_cell(editor, false));
                self.rows[row].cells.splice(at..at, fresh);
            }
            return;
        }
        for row in anchor.row..anchor.row + anchor.rowspan {
            for column in anchor.column..anchor.column + anchor.colspan {
                if (row, column) == (anchor.row, anchor.column) {
                    continue;
                }
                let at = TableMap::new(self).declared_before(row, column);
                let cell = empty_cell(editor, false);
                let cells = &mut self.rows[row].cells;
                cells.insert(at.min(cells.len()), cell);
            }
        }
    }
}
