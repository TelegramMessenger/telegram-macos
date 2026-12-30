use crate::{Pair, Rect};
use telegram_particles::emoji_pattern;
use telegram_particles::gift_pattern::{self, StillItem, group, squeezed, visibility};

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Export {
    pub card: Rect,
    pub scale: f64,
    pub center: Pair,
    canvas: Pair,
    screen: Pair,
    screen_card: Rect,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Picture {
    Symbol,
    Model,
    Emoji(u32),
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Sprite {
    pub picture: Picture,
    pub center: Pair,
    pub side: f64,
    pub degrees: f64,
    pub opacity: f64,
    pub group: u8,
}

impl Export {
    pub fn new(canvas: Pair, screen: Pair, screen_card: Rect) -> Self {
        let card = screen_card.export(canvas, screen);
        let scale = card.size[0] / screen_card.size[0].max(1.0);
        let center = card.map(screen.map(|side| side * 0.5), &screen_card);
        Self { card, scale, center, canvas, screen, screen_card }
    }

    pub fn gifts(&self) -> Option<Vec<Sprite>> {
        let still = gift_pattern::still(self.screen)?;
        let item = |picture, item: &StillItem| {
            self.sprite(picture, item.point, item.side, item.degrees, item.opacity, group(item.hash))
        };
        let symbols = still.symbols.iter().filter_map(|symbol| item(Picture::Symbol, symbol));
        Some(symbols.chain(still.models.iter().filter_map(|model| item(Picture::Model, model))).collect())
    }

    pub fn emoji(&self, files: usize) -> Option<Vec<Sprite>> {
        let still = emoji_pattern::still(self.screen, files)?;
        let sprites = still.iter().filter_map(|emoji| {
            self.sprite(Picture::Emoji(emoji.index), emoji.point, emoji.side, emoji.degrees, 1.0, emoji.group)
        });
        Some(sprites.collect())
    }

    fn sprite(
        &self,
        picture: Picture,
        point: Pair,
        side: f64,
        degrees: f64,
        opacity: f64,
        group: u8,
    ) -> Option<Sprite> {
        let (center, squeeze) = squeezed(self.card.map(point, &self.screen_card), self.canvas);
        let alpha = visibility(squeeze);
        let side = side * self.scale * squeeze;
        (alpha > 0.0).then(|| Sprite { picture, center, side, degrees, opacity: (alpha * opacity).min(1.0), group })
    }
}
