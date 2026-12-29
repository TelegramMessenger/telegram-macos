use crate::Table;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Rect {
    pub top: i64,
    pub left: i64,
    pub bottom: i64,
    pub right: i64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Anchor<Id> {
    pub id: Id,
    pub row: usize,
    pub column: usize,
    pub colspan: usize,
    pub rowspan: usize,
}

#[derive(Clone, Debug)]
pub struct TableMap<Id> {
    rows: usize,
    columns: usize,
    anchors: Vec<Anchor<Id>>,
    owners: Vec<Option<usize>>,
    well_formed: bool,
    max_rowspan: usize,
}

impl<Id: Clone> TableMap<Id> {
    pub fn new<Block, Style>(table: &Table<Id, Block, Style>) -> Self {
        let (rows, columns) = (table.rows.len(), table.columns.len());
        let mut owners = vec![None; rows * columns];
        let mut anchors = Vec::new();
        let mut clamped = false;
        let mut max_rowspan = 1;
        let filled = if columns == 0 { &[] } else { table.rows.as_slice() };
        for (row, cells) in filled.iter().enumerate() {
            let mut column = 0;
            for cell in &cells.cells {
                while column < columns && owners[row * columns + column].is_some() {
                    column += 1;
                }
                if column >= columns {
                    clamped = true;
                    continue;
                }
                let asked = (cell.colspan.max(1), cell.rowspan.max(1));
                let colspan = asked.0.min((columns - column) as i64) as usize;
                let rowspan = asked.1.min((rows - row) as i64) as usize;
                max_rowspan = max_rowspan.max(rowspan);
                clamped |= asked != (colspan as i64, rowspan as i64);
                for covered in row..row + rowspan {
                    let start = covered * columns + column;
                    owners[start..start + colspan].fill(Some(anchors.len()));
                }
                anchors.push(Anchor { id: cell.id.clone(), row, column, colspan, rowspan });
                column += colspan;
            }
        }
        let well_formed = !clamped && owners.iter().all(Option::is_some);
        Self { rows, columns, anchors, owners, well_formed, max_rowspan }
    }

    pub fn rows(&self) -> usize {
        self.rows
    }

    pub fn columns(&self) -> usize {
        self.columns
    }

    pub fn anchors(&self) -> &[Anchor<Id>] {
        &self.anchors
    }

    pub fn is_well_formed(&self) -> bool {
        self.well_formed
    }

    pub(crate) fn covers_each_slot_once(&self) -> bool {
        self.well_formed
            && self.anchors.iter().try_fold(self.owners.len(), |left, a| left.checked_sub(a.rowspan * a.colspan))
                == Some(0)
    }

    pub fn anchor(&self, row: usize, column: usize) -> Option<&Anchor<Id>> {
        if row >= self.rows || column >= self.columns {
            return None;
        }
        self.owners[row * self.columns + column].map(|at| &self.anchors[at])
    }

    pub fn covering(&self, row: usize, column: usize) -> Option<Rect> {
        self.anchor(row, column).map(|anchor| Rect {
            top: anchor.row as i64,
            left: anchor.column as i64,
            bottom: (anchor.row + anchor.rowspan) as i64 - 1,
            right: (anchor.column + anchor.colspan) as i64 - 1,
        })
    }

    pub fn cells_in(&self, rect: Rect) -> Vec<Anchor<Id>> {
        let top = rect.top.max(0);
        let bottom = rect.bottom.min(self.rows as i64 - 1);
        let left = rect.left.max(0);
        let right = rect.right.min(self.columns as i64 - 1);
        let mut found = Vec::new();
        if rect.top > rect.bottom || rect.left > rect.right || top > bottom || left > right {
            return found;
        }
        if self.max_rowspan == 1 {
            for row in top as usize..=bottom as usize {
                let start = row * self.columns;
                let slots = &self.owners[start + left as usize..=start + right as usize];
                for run in slots.chunk_by(|a, b| a == b) {
                    if let Some(at) = run[0] {
                        found.push(self.anchors[at].clone());
                    }
                }
            }
            return found;
        }
        let mut seen = vec![false; self.anchors.len()];
        for row in top as usize..=bottom as usize {
            for column in left as usize..=right as usize {
                if let Some(at) = self.owners[row * self.columns + column]
                    && !std::mem::replace(&mut seen[at], true)
                {
                    found.push(self.anchors[at].clone());
                }
            }
        }
        found
    }

    fn include_spans(&self, area: Rect, next: &mut Rect) {
        let earliest = area.top.saturating_sub((self.max_rowspan - 1) as i64);
        let start = self.anchors.partition_point(|anchor| (anchor.row as i64) < earliest);
        let end = self.anchors.partition_point(|anchor| anchor.row as i64 <= area.bottom);
        for anchor in &self.anchors[start.min(end)..end] {
            if anchor.rowspan == 1 && anchor.colspan == 1 {
                continue;
            }
            let (top, left) = (anchor.row as i64, anchor.column as i64);
            let bottom = top + anchor.rowspan as i64 - 1;
            let right = left + anchor.colspan as i64 - 1;
            if bottom >= area.top && left <= area.right && right >= area.left {
                next.top = next.top.min(top);
                next.left = next.left.min(left);
                next.bottom = next.bottom.max(bottom);
                next.right = next.right.max(right);
            }
        }
    }

    pub fn expanded(&self, rect: Rect) -> Rect {
        if self.anchors.len() == self.owners.len() {
            return rect;
        }
        let mut current = rect;
        let mut next = rect;
        self.include_spans(current, &mut next);
        while next != current {
            let previous = current;
            current = next;
            if current.left != previous.left || current.right != previous.right {
                self.include_spans(current, &mut next);
                continue;
            }
            if current.top < previous.top {
                self.include_spans(Rect { bottom: previous.top - 1, ..current }, &mut next);
            }
            if current.bottom > previous.bottom {
                self.include_spans(Rect { top: previous.bottom + 1, ..current }, &mut next);
            }
        }
        current
    }

    pub(crate) fn declared_before(&self, row: usize, column: usize) -> usize {
        let start = self.anchors.partition_point(|anchor| anchor.row < row);
        let cells = self.anchors[start..].iter().take_while(|anchor| anchor.row == row);
        cells.filter(|anchor| anchor.column < column).count()
    }
}
