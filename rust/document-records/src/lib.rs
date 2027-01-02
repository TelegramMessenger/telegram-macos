#![forbid(unsafe_code)]

mod attributed;
mod bytes;
mod card;
mod contact;
mod crop;
mod formula;
mod inline;
pub mod json;
pub mod limits;
mod links;
mod markdown;
mod marks;
mod messages;
mod pages;
mod pictures;
pub mod recognition;
mod records;
mod signs;
mod units;
mod wallpaper;

pub use attributed::{Attachment, Run, Runs, Span, Spans, Text};
pub use card::{cards, contact};
pub use contact::{Birthday, Contact, Field, FieldKind};
pub use crop::{Crop, Subject, crop, crop_reply};
pub use formula::{FormulaMetrics, FormulaRaster};
pub use inline::{Entities, Entity, Inline, Style};
pub use links::{absolute_link, host, is_plain_link, is_safe_link, web_host};
pub use markdown::{Block, Component, Markdown, MarkdownRun};
pub use marks::{Mark, MarkKind, read_marks, write_marks};
pub use messages::{Format, Labels, Reply, Request, needs_pdf_service};
pub use pages::{NaturalFrame, Page, RasterFrame, SurfaceLayout};
pub use pictures::{Favicon, Preview};
pub use records::{Record, Records};
pub use units::utf16_marks;
pub use wallpaper::{Metadata, Wallpaper, WallpaperResult};
