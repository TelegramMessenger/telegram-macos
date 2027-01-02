use super::*;
use blocks::Place;

pub type Size = (i32, i32);

fn size(value: Option<Size>) -> Value<'static> {
    value.map_or(Null, |(width, height)| List(vec![Double(width.into()), Double(height.into())]))
}

impl<'a> Builder<'a> {
    fn key(&mut self, prefix: &str) -> String {
        let n = self.item;
        self.item += 1;
        format!("{prefix}_{n}")
    }

    fn tile(&mut self, key: String, kind: &'static str, drawing: u32, mut fields: Fields<'a>) -> Value<'a> {
        fields.insert("key", string(key.clone()));
        fields.insert("kind", string(kind));
        fields.insert("image", string(format!("media:{key}")));
        if fields.place("gif").is_none() {
            fields.insert("gif", Null);
        }
        self.drawn.push(List(vec![string(key), Int(drawing.into())]));
        Record(fields)
    }

    pub(super) fn thumbnail(&mut self, drawing: Option<u32>, name: &'static str) -> Value<'a> {
        let Some(drawing) = drawing else { return Null };
        let key = self.key(name);
        self.tile(key, name, drawing, Fields::default())
    }

    fn gallery_tile(&mut self, block: &Block<'a>, prefix: &str) -> Option<(Value<'a>, Option<Size>)> {
        let mut fields = Fields::from([("index", Int(self.gallery.len() as i64))]);
        let key;
        let (kind, drawing, picture, dimensions) = match block {
            Block::Image { drawing, picture, size, url, webpage_id, spoiler, .. } => {
                key = self.key(prefix);
                if *spoiler {
                    fields.insert("spoiler", Bool(true));
                }
                fields.insert("url", url.map_or(Null, string));
                fields.insert("webpageId", string(*webpage_id));
                ("photo", *drawing, *picture, Some(*size))
            }
            Block::Video { drawing, picture, size, file, autoplay, spoiler, .. } => {
                key = self.key(prefix);
                if *spoiler {
                    fields.insert("spoiler", Bool(true));
                }
                fields.insert("url", Null);
                fields.insert("webpageId", string(""));
                if *autoplay {
                    fields.insert("gif", string(format!("instant-page-gif:{key}_{file}")));
                }
                ("video", *drawing, *picture, *size)
            }
            _ => return None,
        };
        self.gallery.push(Int(picture.into()));
        Some((self.tile(key, kind, drawing, fields), dimensions))
    }

    pub(super) fn media_block(&mut self, block: &Block<'a>, place: Place) -> Result<bool, TooDeep> {
        match block {
            Block::Video { size: None, .. } => Ok(false),
            Block::Image { caption, .. } | Block::Video { caption, .. } => {
                let prefix = if matches!(block, Block::Video { .. }) { "video" } else { "image" };
                let Some((tile, dimensions)) = self.gallery_tile(block, prefix) else { return Ok(false) };
                self.captioned("media", caption, place, Fields::from([("tile", tile), ("size", size(dimensions))]))
            }
            Block::Collage(children, caption) => {
                let tiles: Vec<_> = children
                    .iter()
                    .filter_map(|child| self.gallery_tile(child, "collage").map(|tile| tile.0))
                    .collect();
                if tiles.is_empty() {
                    return Ok(false);
                }
                let fields = Fields::from([("tiles", List(tiles)), ("total", Int(children.len() as i64))]);
                self.captioned("collage", caption, place, fields)
            }
            Block::Slideshow(children, caption) => {
                let mut slides = vec![];
                for child in children.iter().filter(|child| matches!(child, Block::Image { .. })) {
                    if let Some((tile, dimensions)) = self.gallery_tile(child, "slide") {
                        slides.push(Record(Fields::from([("tile", tile), ("size", size(dimensions))])));
                    }
                }
                if slides.is_empty() {
                    return Ok(false);
                }
                self.captioned("slideshow", caption, place, Fields::from([("slides", List(slides))]))
            }
            Block::Audio { picture, file, music, title, performer, caption, document } => {
                self.audio.insert(file, self.gallery.len());
                self.gallery.push(Int((*picture).into()));
                let mut fields = Fields::from([
                    ("audio", string(*file)),
                    ("music", Bool(*music)),
                    ("title", string(*title)),
                    ("performer", string(*performer)),
                ]);
                if *document {
                    fields.insert("document", Bool(true));
                }
                self.captioned("audio", caption, place, fields)
            }
            Block::Map { drawing, latitude, longitude, size: dimensions, caption } => {
                let key = self.key("map");
                let fields = Fields::from([("latitude", Double(*latitude)), ("longitude", Double(*longitude))]);
                let tile = self.tile(key, "map", *drawing, fields);
                let fields = Fields::from([("size", size(Some(*dimensions))), ("tile", tile)]);
                self.captioned("media", caption, place, fields)
            }
            Block::Embed { embed, cover, url, size: dimensions, stretch, blocked, caption } => {
                let key = self.key("embed");
                let hosted = Fields::from([("key", string(key.clone())), ("stretch", Bool(*stretch))]);
                let mut fields = Fields::from([("size", size(*dimensions)), ("embed", Record(hosted))]);
                if let (Some(url), Some(cover)) = (url, cover) {
                    fields.insert("tile", self.tile(key, "cover", *cover, Fields::from([("url", string(*url))])));
                } else if *blocked {
                    fields.insert("blocked", Bool(true));
                } else {
                    let tile = Fields::from([("key", string(key.clone())), ("kind", string("web"))]);
                    fields.insert("tile", Record(tile));
                    self.embeds.push(List(vec![string(key), Int((*embed).into())]));
                }
                self.captioned("media", caption, place, fields)
            }
            _ => Ok(false),
        }
    }
}
