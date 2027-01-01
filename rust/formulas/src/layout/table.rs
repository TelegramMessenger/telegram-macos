use super::Typesetter;
use super::line::Line;
use super::nodes::{Chain, Id, Node, Part};
use crate::font::Constant;
use crate::formula::{Alignment, TableId};
use crate::numbers::{Point, least, most};

impl Typesetter<'_> {
    pub(super) fn table(&mut self, table: TableId, line: Line) -> Id {
        let table = *self.formula.table(table);
        if table.columns == 0 || table.rows == 0 {
            return self.nodes.empty_list();
        }
        let size = self.style_size(line);
        let mut widths = vec![0.0; table.columns as usize];
        let mut column = 0;
        let mut starts_row = true;
        let starts = self.formula.cells(&table).filter(|cell| std::mem::replace(&mut starts_row, cell.ends_row));
        let mut rules: Vec<_> = starts.map(|cell| cell.has_rule_above).collect();
        let cells: Vec<_> = self.formula.cells(&table).map(|cell| (cell.list, cell.ends_row)).collect();
        let cells = cells.into_iter().map(|(list, ends_row)| {
            let line = Line { is_final: false, ..line };
            let id = self.styled_line(list, line, table.cell_style).unwrap_or_else(|| self.nodes.empty_list());
            widths[column] = most(self.nodes[id].width, widths[column]);
            column = if ends_row { 0 } else { column + 1 };
            (id, ends_row)
        });
        let cells: Vec<_> = cells.collect();
        let spacing = f64::from(table.column_spacing) * (size / 18.0);
        let columns: Vec<_> = widths.into_iter().zip(self.formula.alignments(&table)).collect();
        let has_rules = rules.contains(&true) || table.ends_with_rule;
        let column_rules = self.formula.column_rules(&table);
        let margin = |count| if has_rules || count > 0 { spacing / 2.0 } else { 0.0 };
        let (margin, closing) = (margin(column_rules[0]), margin(column_rules[columns.len()]));
        let mut rows = self.rows(cells, &columns, spacing, margin);
        let texts: Vec<_> = self.nodes.ids(rows.first).collect();
        if has_rules {
            rules.push(table.ends_with_rule);
            let width = self.nodes.measured(rows.first)[2] + closing;
            self.place_ruled_rows(&mut rows, &rules, width, size);
        } else {
            self.place_rows(rows, f64::from(table.row_spacing), size);
        }
        if column_rules.iter().any(|&count| count > 0) {
            self.place_column_rules(&mut rows, &texts, &columns, &column_rules, [spacing, margin, closing], size);
        }
        self.nodes.list(rows)
    }

    fn rows(&mut self, cells: Vec<(Id, bool)>, columns: &[(f64, Alignment)], spacing: f64, margin: f64) -> Chain {
        let (mut rows, mut row) = (Chain::default(), Chain::default());
        let (mut column, mut start) = (0, margin);
        for (cell, ends_row) in cells {
            let (width, alignment) = columns[column];
            let space = width - self.nodes[cell].width;
            let x = match alignment {
                Alignment::Right => start + space,
                Alignment::Center => start + space / 2.0,
                Alignment::Left => start,
            };
            self.nodes.append(&mut row, cell, Point { x, y: 0.0 });
            (column, start) = (column + 1, start + (width + spacing));
            if ends_row {
                let list = self.nodes.list(std::mem::take(&mut row));
                self.nodes.append(&mut rows, list, Point::default());
                (column, start) = (0, margin);
            }
        }
        rows
    }

    fn place_column_rules(
        &mut self,
        rows: &mut Chain,
        texts: &[Id],
        columns: &[(f64, Alignment)],
        counts: &[usize],
        [spacing, margin, closing]: [f64; 3],
        size: f64,
    ) {
        let thickness = self.units(Constant::FractionRuleThickness, size);
        let (mut top, mut bottom) = (f64::MIN, f64::MAX);
        let ids: Vec<_> = self.nodes.ids(rows.first).collect();
        for id in ids {
            let [reach, drop] = if texts.contains(&id) { [0.84 * size, 0.36 * size] } else { [0.0; 2] };
            let Node { ascent, descent, at, .. } = self.nodes[id];
            top = most(top, at.y + most(ascent, reach));
            bottom = least(bottom, at.y - most(descent, drop));
        }
        let half = (top - bottom) / 2.0;
        let kept = self.nodes.keep([top - bottom]);
        let separation = 0.2 * size;
        let total = columns.iter().map(|column| column.0).sum::<f64>() + spacing * (columns.len() - 1) as f64;
        let mut start = margin;
        for (index, &count) in counts.iter().enumerate() {
            let last = index == columns.len();
            let span = separation * count.saturating_sub(1) as f64 + thickness;
            let left = if index == 0 {
                0.0
            } else if last {
                margin + total + closing - span
            } else {
                start - (spacing + span) / 2.0
            };
            for line in 0..count {
                let rule = self.nodes.add(Part::Rule { thickness: kept }, [half, half, thickness]);
                let x = left + separation * line as f64;
                self.nodes.append(rows, rule, Point { x, y: bottom + half });
            }
            if let Some(column) = columns.get(index) {
                start += column.0 + spacing;
            }
        }
    }

    fn place_ruled_rows(&mut self, rows: &mut Chain, rules: &[bool], width: f64, size: f64) {
        let thickness = self.units(Constant::FractionRuleThickness, size);
        let kept = self.nodes.keep([thickness]);
        let ids: Vec<_> = self.nodes.ids(rows.first).collect();
        let gap = 0.1 * size;
        let (mut position, mut below) = (0.0, 0.0);
        let (mut top, mut bottom) = (f64::MIN, 0.0);
        for (index, has_rule) in rules.iter().enumerate() {
            let row = ids.get(index).copied();
            let [ascent, descent] = row.map_or([0.0; 2], |row| [self.nodes[row].ascent, self.nodes[row].descent]);
            if *has_rule {
                if index > 0 {
                    position -= most(below + gap, 0.36 * size);
                }
                let rule = self.nodes.add(Part::Rule { thickness: kept }, [thickness / 2.0, thickness / 2.0, width]);
                self.nodes.append(rows, rule, Point { x: 0.0, y: position });
                (top, bottom) = (most(top, position + thickness / 2.0), position - thickness / 2.0);
                position -= most(ascent + gap, 0.84 * size);
            } else if index > 0 {
                position -= most(below + ascent + gap, 1.2 * size);
            }
            if let Some(row) = row {
                self.nodes[row].at.y = position;
                (top, bottom) = (most(top, position + ascent), position - descent);
            }
            below = descent;
        }
        let shift = 0.5 * (top + bottom) - self.units(Constant::AxisHeight, size);
        let mut next = rows.first;
        while let Some(id) = next {
            self.nodes[id].at.y -= shift;
            next = self.nodes[id].next;
        }
    }

    fn place_rows(&mut self, rows: Chain, spacing: f64, size: f64) {
        let Some(first) = rows.first else { return };
        let opening = spacing * 0.3 * size;
        let baseline_skip = opening + 1.2 * size;
        let line_skip = opening + 0.1 * size;
        let Node { ascent, descent, .. } = self.nodes[first];
        let (mut position, mut previous_descent) = (0.0, descent);
        let mut next = self.nodes[first].next;
        while let Some(row) = next {
            let Node { ascent, descent, .. } = self.nodes[row];
            let is_tight = baseline_skip - (previous_descent + ascent) < opening;
            position -= if is_tight { previous_descent + ascent + line_skip } else { baseline_skip };
            self.nodes[row].at.y = position;
            previous_descent = descent;
            next = self.nodes[row].next;
        }
        let descent = -position + previous_descent;
        let shift = 0.5 * (ascent - descent) - self.units(Constant::AxisHeight, size);
        let mut next = rows.first;
        while let Some(row) = next {
            self.nodes[row].at.y -= shift;
            next = self.nodes[row].next;
        }
    }
}
