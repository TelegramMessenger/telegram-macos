use crate::{DATE_GAP, Plan, RIGHT_HEIGHT, Rect, Row, Size, finite, minimum};

#[derive(Clone, Copy, Debug)]
pub enum CardKind {
    Contact { phone_width: Option<f64> },
    Call { text_x: f64, subtitle_width: f64 },
    Todo { force_right_line: bool },
    Giveaway,
    Invoice { photo: bool, bubble_inset: f64 },
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Measurement {
    pub size: Size,
    pub stamp: Size,
    pub reply_fill: f64,
    pub reactions_width: Option<f64>,
    pub elements_inset: f64,
    pub below: bool,
}

fn max(a: f64, b: f64) -> f64 {
    if b >= a { b } else { a }
}

impl CardKind {
    pub fn measure(
        self,
        mut size: Size,
        stamp_width: f64,
        block: f64,
        name: f64,
        forward: f64,
        reactions: bool,
    ) -> Measurement {
        let stamp = Size { width: stamp_width, height: RIGHT_HEIGHT };
        if let Self::Invoice { photo, bubble_inset } = self {
            return Measurement {
                size,
                stamp,
                reply_fill: if photo { size.width + 2.0 * (1.0 - bubble_inset) } else { max(size.width, name) },
                reactions_width: None,
                elements_inset: if photo { bubble_inset } else { 0.0 },
                below: false,
            };
        }
        let reactions_width = reactions.then_some(if matches!(self, Self::Giveaway) { size.width } else { block });
        if let Self::Call { text_x, subtitle_width } = self {
            let inline = text_x + subtitle_width + DATE_GAP + stamp_width;
            if inline <= block {
                size.width = max(size.width, inline);
            }
        }
        size.width = max(size.width, stamp_width);
        let available = size.width - (stamp_width + DATE_GAP);
        let below = !reactions
            && match self {
                Self::Contact { phone_width } => phone_width.is_some_and(|width| width + 50.0 > available),
                Self::Call { text_x, subtitle_width } => subtitle_width + text_x > available,
                Self::Todo { force_right_line } => force_right_line,
                Self::Giveaway => true,
                Self::Invoice { .. } => false,
            };
        let reply_fill = max(max(max(8.0, size.width), name), forward);
        Measurement { size, stamp, reply_fill, reactions_width, elements_inset: 0.0, below }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Card {
    pub row_width: f64,
    pub content_size: Size,
    pub row: Row,
    pub drawable: bool,
}

impl Plan {
    pub fn card(
        &self,
        row_width: f64,
        block: Option<f64>,
        fallback_block: Option<f64>,
        leading: bool,
        size: Size,
    ) -> Card {
        if self.bubble.is_some_and(|r| r.finite())
            && self.content.is_some_and(|r| r.finite())
            && self.stamp.is_some_and(|r| r.finite())
            && self.height.is_some_and(f64::is_finite)
        {
            Card { row_width, content_size: size, row: self.row(block, leading), drawable: true }
        } else {
            let row = Row { block_width: finite(fallback_block), height: size.height, ..Row::default() };
            Card { row_width, row, ..Card::default() }
        }
    }
}

impl Card {
    pub fn placed(&self, row_width: f64, stamp: Rect, dx: f64) -> Self {
        let row = Row {
            bubble: self.row.bubble.offset(dx, 0.0),
            content: self.row.content.offset(dx, 0.0),
            stamp,
            ..self.row
        };
        Self { row_width, row, ..*self }
    }

    pub fn moved(&self, row_width: f64, leading: Option<bool>, x: f64) -> Option<Self> {
        if leading != Some(self.row.leading) || !x.is_finite() {
            return None;
        }
        let dx = x - minimum(self.row.bubble.x, self.row.bubble.size.width);
        Some(self.placed(row_width, self.row.stamp.offset(dx, 0.0), dx))
    }
}
