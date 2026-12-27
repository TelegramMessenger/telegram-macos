use crate::{Crop, NonAsciiName};

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Kind {
    Playback,
    Thumbnails,
    Preview,
}

#[derive(Default)]
pub struct Requests {
    latest: [i64; 3],
    crop: Option<Crop>,
    revision: i64,
}

impl Requests {
    pub fn begin(&mut self, kind: Kind) -> Option<i64> {
        let latest = &mut self.latest[kind as usize];
        *latest = latest.checked_add(1)?;
        Some(*latest)
    }

    pub fn is_latest(&self, request: i64, kind: Kind) -> bool {
        request > 0 && self.latest[kind as usize] == request
    }

    pub fn needs_thumbnails(&self, crop: Crop) -> bool {
        self.crop != Some(crop)
    }

    pub fn begin_thumbnails(&mut self, crop: Crop) -> Option<i64> {
        let id = self.begin(Kind::Thumbnails)?;
        self.crop = Some(crop);
        Some(id)
    }

    pub fn next_revision(&mut self) -> Option<i64> {
        self.revision = self.revision.checked_add(1)?;
        Some(self.revision)
    }

    pub fn stop(&mut self) -> Option<()> {
        if self.latest.contains(&i64::MAX) {
            return None;
        }
        for latest in &mut self.latest {
            *latest += 1;
        }
        self.crop = None;
        Some(())
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Image {
    Cover,
    SmallCover,
    Thumbnail(Option<usize>),
    Missing,
}

impl Image {
    pub fn animated(self) -> bool {
        matches!(self, Self::Thumbnail(_))
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ImageLookup {
    pub handles: bool,
    pub image: Option<Image>,
}

impl ImageLookup {
    pub fn named(name: &str, thumbnail_count: usize) -> Result<Self, NonAsciiName> {
        if !name.is_ascii() {
            return Err(NonAsciiName);
        }
        let mut parts = name.split(':').filter(|part| !part.is_empty());
        let image = parts.nth(1).map(|part| match part {
            "cover" => Image::Cover,
            "coverSmall" => Image::SmallCover,
            "thumb" => {
                let index = parts
                    .next()
                    .and_then(|part| part.parse::<i64>().ok())
                    .and_then(|index| usize::try_from(index).ok())
                    .filter(|index| *index < thumbnail_count);
                Image::Thumbnail(index)
            }
            _ => Image::Missing,
        });
        Ok(Self { handles: name.starts_with("videoAvatar:"), image })
    }
}
