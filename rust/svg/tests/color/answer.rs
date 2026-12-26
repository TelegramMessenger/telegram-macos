use super::cases::Case;
use telegram_svg::color::{
    ColorPicture, Declaration, Family, Ink, Kind, Look, Matrix, Name, Paint, Reference, Span, Tint, Tree,
};

struct Answer<'a> {
    bytes: Vec<u8>,
    tree: &'a Tree,
}

pub fn answer(case: &Case) -> Vec<u8> {
    let Ok(tree) = Tree::read(case.data.clone()) else {
        return vec![0];
    };
    let mut answer = Answer { bytes: vec![1], tree: &tree };
    let room = case.size.map(|side| side as f32);
    answer.tree();
    answer.size(&case.data, room);
    answer.looks(if case.limit > 0 { case.limit as usize } else { 1 << 40 }, room);
    answer.bytes
}

fn places(target: Option<usize>) -> usize {
    target.map_or(0, |target| target + 1)
}

impl Answer<'_> {
    fn counts<const COUNT: usize>(&mut self, values: [usize; COUNT]) {
        self.bytes.extend(values.iter().flat_map(|&value| (value as u32).to_le_bytes()));
    }

    fn flags<const COUNT: usize>(&mut self, values: [bool; COUNT]) {
        self.bytes.extend(values.map(u8::from));
    }

    fn floats<const COUNT: usize>(&mut self, values: [f32; COUNT]) {
        let plain = values.map(|value| if value.is_nan() { f32::NAN } else { value });
        self.bytes.extend(plain.iter().flat_map(|value| value.to_le_bytes()));
    }

    fn text(&mut self, text: Option<&[u8]>) {
        self.counts([text.map_or(0, |text| text.len() + 1)]);
        self.bytes.extend(text.unwrap_or_default());
    }

    fn span(&mut self, span: Option<Span>) {
        self.text(span.map(|span| self.tree.text(span)));
    }

    fn reference(&mut self, reference: Option<Reference>) {
        let target = reference.and_then(|reference| reference.target);
        self.counts([reference.map_or(0, |reference| reference.length + 1), places(target)]);
    }

    fn matrix(&mut self, matrix: Option<Matrix>) {
        self.flags([matrix.is_some()]);
        if let Some(Matrix { a, b, c, d, x, y }) = matrix {
            self.floats([a, b, c, d, x, y]);
        }
    }

    fn paint(&mut self, paint: Option<Paint>) {
        let Some(paint) = paint else {
            return self.counts([0]);
        };
        match paint.ink {
            Ink::None => self.counts([1]),
            Ink::Current => self.counts([2]),
            Ink::Tint(tint) => {
                self.counts([3]);
                self.floats(tint);
            }
            Ink::ContextFill => self.counts([4]),
            Ink::ContextStroke => self.counts([5]),
        }
        self.reference(paint.server);
        self.flags([paint.is_none()]);
        self.floats(paint.tint([0.25, 0.5, 0.75, 1.0]).unwrap_or(Tint::default()));
    }

    fn look(&mut self, look: &Look) {
        let (own, letters) = (&look.own, &look.letters);
        self.floats([own.opacity, own.stop_opacity, own.flood_opacity]);
        self.paint(Some(own.stop_color));
        self.paint(Some(own.flood_color));
        self.flags([own.is_shown, own.overflows, own.is_alpha_mask, own.is_isolated]);
        self.counts([own.blend as usize]);
        self.reference(own.clip);
        self.span(own.clip_shape);
        self.reference(own.mask);
        self.span(own.filter);
        self.matrix(own.matrix);
        self.floats(look.color);
        self.paint(Some(look.fill));
        self.paint(look.stroke);
        self.floats([look.fill_opacity, look.stroke_opacity, look.width, look.miter_limit]);
        self.floats([look.dash_offset, look.font_size]);
        let dashes = look.dashes.as_deref().unwrap_or_default();
        self.counts([look.cap.into(), look.join.into(), dashes.len()]);
        self.bytes.extend(dashes.iter().flat_map(|size| size.to_le_bytes()));
        self.flags([look.is_even_odd, look.clips_even_odd, look.is_visible]);
        self.flags([look.strokes_first, look.is_linear_filter, look.is_smooth]);
        self.counts([match letters.family {
            Family::Sans => 0,
            Family::Serif => 1,
            Family::Mono => 2,
        }]);
        self.flags([letters.is_bold, letters.is_italic, letters.keeps_spaces]);
        self.flags([letters.is_right_to_left, letters.is_vertical]);
        self.floats([letters.anchor, letters.spacing, letters.word_spacing]);
        self.counts([letters.baseline as usize, letters.alignment.map_or(0, |baseline| baseline as usize + 1)]);
        self.span(letters.shift);
        look.markers.iter().for_each(|&marker| self.reference(marker));
    }

    fn declarations(&mut self, declarations: &[Declaration], is_known: fn(Name) -> bool) {
        let known = declarations.iter().filter(|declaration| is_known(declaration.name));
        self.counts([known.clone().count()]);
        for declaration in known {
            self.text(Some(declaration.name.word()));
            self.span(Some(declaration.value()));
        }
    }

    fn tree(&mut self) {
        let tree = self.tree;
        self.flags([tree.has_blends]);
        self.counts([tree.elements().len()]);
        for (index, element) in tree.elements().iter().enumerate() {
            let kind = element.kind;
            self.flags([kind == Kind::Characters, kind.is_shape(), kind.is_drawn()]);
            self.flags([element.is_conditional, kind == Kind::Image]);
            self.text(Some(tree.text_of(index)));
            self.counts([element.cost as usize, places(element.parent()), tree.children(index).count()]);
            tree.children(index).for_each(|child| self.counts([child]));
            self.declarations(tree.attributes(index), |_| true);
            let id = tree.attribute(index, Name::Id);
            let is_known = id.is_some_and(|id| tree.element(id) == Some(index));
            self.counts([places(tree.link(index)), is_known.into()]);
        }
    }

    fn size(&mut self, data: &[u8], room: [f32; 2]) {
        let picture = ColorPicture::read(data.to_vec());
        let frame = self.tree.attribute(0, Name::ViewBox).and_then(telegram_svg::color::Frame::parse);
        self.flags([frame.is_some()]);
        if let Some(frame) = frame {
            self.floats(frame.origin);
            self.floats(frame.size);
            let aspect = self.tree.attribute(0, Name::PreserveAspectRatio).unwrap_or_default();
            self.matrix(Some(frame.matrix(room, aspect)));
        }
        match picture.map(|picture| picture.size) {
            Ok(None) => self.counts([2]),
            Ok(Some(size)) => {
                self.counts([1]);
                self.floats(size);
            }
            Err(_) => self.counts([0]),
        }
    }

    fn looks(&mut self, mut left: usize, view: [f32; 2]) {
        let tree = self.tree;
        let mut looks: Vec<Look> = Vec::new();
        for (index, element) in tree.elements().iter().enumerate() {
            let mut look = element.parent().map_or(Look::PLAIN, |parent| looks[parent].clone());
            if element.kind != Kind::Characters {
                let declarations = tree.declarations(index, |more| {
                    let allows = more <= left;
                    left -= if allows { more } else { 0 };
                    allows
                });
                self.flags([declarations.is_some()]);
                if let Some(declarations) = declarations {
                    self.declarations(&declarations, Name::is_of_a_look);
                    look.read(tree, &declarations, view);
                    self.look(&look);
                }
            }
            looks.push(look);
        }
        self.counts([left]);
    }
}
