use super::*;
use blocks::Place;

pub type Size = (f64, f64);

pub enum Media<'a> {
    Photo(Option<Size>),
    File { namespace: i32, id: i64, dimensions: Option<Size>, music: Option<(&'a str, &'a str)> },
}

pub enum Drawing<'a> {
    Photo(&'a str),
    Thumbnail(&'a str),
    Cover(&'a str),
    Video(&'a str, bool),
    Map(&'a Block<'a>),
}

fn size(value: Option<Size>) -> Result<Value, Refusal> {
    match value {
        None => Ok(Null),
        Some((w, h)) if w.is_finite() && h.is_finite() => Ok(List(vec![Double(w), Double(h)])),
        Some(_) => Err(Refusal::InvalidSize),
    }
}

impl<'a> Builder<'a> {
    fn key(&mut self, prefix: &str) -> String {
        let n = self.item;
        self.item += 1;
        format!("{prefix}_{n}")
    }

    fn tile(&mut self, key: String, kind: &str, drawing: Drawing<'a>, mut fields: Fields) -> Value {
        let gif = match drawing {
            Drawing::Video(file, true) => match self.media.get(file) {
                Some(Media::File { id, .. }) => string(format!("instant-page-gif:{key}_{id}")),
                _ => Null,
            },
            _ => Null,
        };
        fields.insert("key", string(&key));
        fields.insert("kind", string(kind));
        fields.insert("image", string(format!("media:{key}")));
        fields.insert("gif", gif);
        self.source.drawn.insert(key, drawing);
        Record(fields)
    }

    pub(super) fn thumbnail(&mut self, id: Option<&'a str>, name: &str) -> Value {
        if let Some(id) = id
            && matches!(self.media.get(id), Some(Media::Photo(_)))
        {
            let key = self.key(name);
            self.tile(key, name, Drawing::Thumbnail(id), Fields::new())
        } else {
            Null
        }
    }

    fn gallery_tile(&mut self, block: &'a Block<'a>, prefix: &str, sized: bool) -> Option<(Value, Option<Size>)> {
        let (drawing, kind, dimensions) = match block {
            Block::Image { id, .. } => {
                let Media::Photo(Some(dims)) = self.media.get(id)? else { return None };
                let drawing = if prefix == "slide" { Drawing::Thumbnail(id) } else { Drawing::Photo(id) };
                (drawing, "photo", Some(*dims))
            }
            Block::Video { id, autoplay, .. } => {
                let Media::File { dimensions, .. } = self.media.get(id)? else { return None };
                if sized && dimensions.is_none() {
                    return None;
                }
                (Drawing::Video(id, *autoplay), "video", *dimensions)
            }
            _ => return None,
        };
        let index = self.source.gallery.len();
        self.source.gallery.push(block);
        let key = self.key(prefix);
        let tile = self.tile(key, kind, drawing, Fields::from([("index", Int(index as i64))]));
        Some((tile, dimensions))
    }

    pub(super) fn media_block(&mut self, block: &'a Block<'a>, place: Place) -> Result<bool, Refusal> {
        match block {
            Block::Image { caption, .. } | Block::Video { caption, .. } => {
                let video = matches!(block, Block::Video { .. });
                let Some((tile, dims)) = self.gallery_tile(block, if video { "video" } else { "image" }, video) else {
                    return Ok(false);
                };
                self.captioned("media", caption, place, Fields::from([("tile", tile), ("size", size(dims)?)]))
            }
            Block::Collage(children, caption) => {
                let tiles: Vec<_> = children
                    .iter()
                    .filter_map(|child| self.gallery_tile(child, "collage", false).map(|p| p.0))
                    .collect();
                if tiles.is_empty() {
                    return Ok(false);
                }
                self.captioned(
                    "collage",
                    caption,
                    place,
                    Fields::from([("tiles", List(tiles)), ("total", Int(children.len() as i64))]),
                )
            }
            Block::Slideshow(children, caption) => {
                let mut slides = vec![];
                for child in children {
                    if matches!(child, Block::Image { .. })
                        && let Some((tile, dims)) = self.gallery_tile(child, "slide", false)
                    {
                        slides.push(Record(Fields::from([("tile", tile), ("size", size(dims)?)])));
                    }
                }
                if slides.is_empty() {
                    return Ok(false);
                }
                self.captioned("slideshow", caption, place, Fields::from([("slides", List(slides))]))
            }
            Block::Audio(id, caption) => {
                let Some(Media::File { namespace, id: file, music, .. }) = self.media.get(id) else { return Ok(false) };
                let key = format!("{namespace}:{file}");
                self.source.audio.insert(key.clone(), self.source.gallery.len());
                self.source.gallery.push(block);
                let (title, performer) = music.unwrap_or_default();
                self.captioned(
                    "audio",
                    caption,
                    place,
                    Fields::from([
                        ("audio", Value::String(key)),
                        ("music", Bool(music.is_some())),
                        ("title", string(title)),
                        ("performer", string(performer)),
                    ]),
                )
            }
            Block::Map { latitude, longitude, size: dims, caption, .. } => {
                let key = self.key("map");
                let fields = Fields::from([("latitude", Double(*latitude)), ("longitude", Double(*longitude))]);
                let tile = self.tile(key, "map", Drawing::Map(block), fields);
                self.captioned("media", caption, place, Fields::from([("size", size(Some(*dims))?), ("tile", tile)]))
            }
            Block::Embed { url, size: dims, caption, stretch, cover, .. } => {
                let key = self.key("embed");
                let embed = Record(Fields::from([("key", string(&key)), ("stretch", Bool(*stretch))]));
                let mut fields = Fields::from([("size", size(*dims)?), ("embed", embed)]);
                if let (Some(url), Some(id)) = (url, cover)
                    && matches!(self.media.get(id), Some(Media::Photo(_)))
                {
                    fields.insert(
                        "tile",
                        self.tile(key, "cover", Drawing::Cover(id), Fields::from([("url", string(url))])),
                    );
                } else if self.blocked {
                    fields.insert("blocked", Bool(true));
                } else {
                    fields.insert("tile", Record(Fields::from([("key", string(&key)), ("kind", string("web"))])));
                    self.source.embeds.insert(key, block);
                }
                self.captioned("media", caption, place, fields)
            }
            _ => Ok(false),
        }
    }
}
