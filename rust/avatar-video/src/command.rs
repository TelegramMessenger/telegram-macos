use crate::{NonAsciiName, Rect, Size, larger, smaller};

pub trait Argument {
    fn as_double(&self) -> Option<f64>;
    fn as_int(&self) -> Option<i64>;
    fn is_truthy(&self) -> bool;
    fn field(&self, name: &str) -> Option<f64>;
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Crop {
    pub rect: Rect,
    pub view: Size,
}

impl Crop {
    fn read<A: Argument>(crop: &A, view: &A) -> Option<Self> {
        let x = crop.field("x")?;
        let y = crop.field("y")?;
        let side = crop.field("side")?;
        let view = Size { width: view.field("width")?, height: view.field("height")? };
        if !x.is_finite() || !y.is_finite() || !side.is_finite() || side <= 0.0 || !view.valid() {
            return None;
        }
        Some(Self { rect: Rect { x, y, size: Size { width: side, height: side } }, view })
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Trim {
    pub start: f64,
    pub end: f64,
}

impl Trim {
    pub fn playhead(self, seconds: f64, duration: f64) -> Option<f64> {
        seconds.is_finite().then(|| smaller(self.end, larger(self.start, seconds / duration)))
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Command {
    Playback { trim: Trim, position: f64, playing: bool },
    Thumbnails { crop: Crop, count: i64, tile: f64 },
    Preview { request: i64, frame: Option<f64>, crop: Crop, trim: Trim, small: f64, animated: bool },
    Export { request: i64, crop: Crop, trim: Trim, frame: Option<f64> },
    Stop,
}

impl Command {
    pub fn parse(name: &str, args: &[impl Argument]) -> Result<Option<Self>, NonAsciiName> {
        if !name.is_ascii() {
            return Err(NonAsciiName);
        }
        Ok(Self::read(name, args))
    }

    fn read(name: &str, args: &[impl Argument]) -> Option<Self> {
        let trim = |index: usize| Some(Trim { start: args[index].as_double()?, end: args[index + 1].as_double()? });
        match name {
            "playback" if args.len() >= 4 => {
                Some(Self::Playback { trim: trim(0)?, position: args[2].as_double()?, playing: args[3].is_truthy() })
            }
            "thumbnails" if args.len() >= 4 => Some(Self::Thumbnails {
                crop: Crop::read(&args[0], &args[1])?,
                count: args[2].as_int().filter(|n| *n > 0)?,
                tile: args[3].as_double().filter(|v| *v > 0.0)?,
            }),
            "preview" if args.len() >= 8 => Some(Self::Preview {
                request: args[0].as_int()?,
                frame: args[1].as_double(),
                crop: Crop::read(&args[2], &args[3])?,
                trim: trim(4)?,
                small: args[6].as_double().filter(|v| *v > 0.0)?,
                animated: args[7].is_truthy(),
            }),
            "export" if args.len() >= 6 => Some(Self::Export {
                request: args[0].as_int()?,
                crop: Crop::read(&args[1], &args[2])?,
                trim: trim(3)?,
                frame: args[5].as_double(),
            }),
            "stop" => Some(Self::Stop),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PreviewReply {
    Ready(bool),
    Done(bool),
}

impl PreviewReply {
    pub fn received(images: bool, animated: bool) -> &'static [Self] {
        match (images, animated) {
            (false, _) => &[Self::Done(false)],
            (true, true) => &[Self::Ready(true)],
            (true, false) => &[Self::Ready(false), Self::Done(true)],
        }
    }

    pub fn event(self) -> (&'static str, bool) {
        match self {
            Self::Ready(animated) => ("previewReady", animated),
            Self::Done(success) => ("previewDone", success),
        }
    }
}
