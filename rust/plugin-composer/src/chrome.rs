use std::collections::BTreeSet;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Frame {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Frame {
    pub(crate) fn moved(self, old: Self) -> bool {
        (self.x - old.x).abs() > 0.5
            || (self.y - old.y).abs() > 0.5
            || (self.width - old.width).abs() > 0.5
            || (self.height - old.height).abs() > 0.5
    }
}

#[derive(Debug, PartialEq)]
pub struct Layout {
    pub top: f64,
    pub leading: f64,
    pub trailing: f64,
    pub collapsed: bool,
    pub badge: Frame,
    pub buttons: Vec<(u64, Frame)>,
}

pub fn removed(current: &[u64], leading: &[u64], trailing: &[u64]) -> Vec<u64> {
    if leading.len() + trailing.len() <= 8 {
        return current.iter().copied().filter(|id| !leading.contains(id) && !trailing.contains(id)).collect();
    }
    let wanted: BTreeSet<_> = leading.iter().chain(trailing).collect();
    current.iter().copied().filter(|id| !wanted.contains(id)).collect()
}

pub fn layout(leading: &[u64], trailing: &[u64], name_width: f64, width: f64, obstruction: f64) -> Layout {
    let mut buttons = Vec::new();
    let mut x = if obstruction > 0. { (obstruction + 8.).max(10.) } else { 10. };
    let frame = |x, width| Frame { x, y: 10., width, height: 32. };
    for &id in leading {
        buttons.push((id, frame(x, 32.)));
        x += 40.;
    }
    let inset = if !leading.is_empty() || obstruction > 0. { x } else { 0. };
    let full = name_width.ceil().min(180.) + 44.;
    let collapsed = width < 420. || full + trailing.len() as f64 * 40. > width * 0.45;
    let badge_width = if collapsed { 32. } else { full };
    let mut right = width - 10. - badge_width;
    let badge = frame(right.max(inset), badge_width);
    for &id in trailing.iter().rev() {
        right -= 40.;
        buttons.push((id, frame(right.max(inset), 32.)));
    }
    Layout { top: 52., leading: inset, trailing: (width - right + 8.).max(0.), collapsed, badge, buttons }
}
