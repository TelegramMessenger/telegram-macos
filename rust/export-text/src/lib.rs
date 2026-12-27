#![forbid(unsafe_code)]

mod assets;
mod bodies;
mod escape;
mod instant_page;
mod json;
mod name;
mod number;
mod pages;
mod parts;
mod template;

pub use assets::{Colors, script, style, userpic};
pub use bodies::{BodyFormat, BodyPage, BodyRanges, message_bodies};
pub use escape::{Marks, escape};
pub use instant_page::{
    Article, Block, Caption, Cell, ItemBody, ListItem, RichText, TextStyle, instant_page_html, instant_page_text,
    plain_text,
};
pub use json::{JsonText, Node};
pub use name::{ExportName, LengthUnit, Names};
pub use pages::{
    Account, ChatEntry, IndexPage, InfoRow, ListEntry, MenuItem, Profile, Story, chats_page, index_page, list_page,
    profile_page, stories_page,
};
pub use template::Template;
