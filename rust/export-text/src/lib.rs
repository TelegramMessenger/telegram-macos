#![forbid(unsafe_code)]

mod assets;
mod escape;
mod json;
mod name;
mod number;
mod pages;
mod parts;
mod template;

pub use assets::{Colors, script, style, userpic};
pub use escape::{Marks, escape};
pub use json::{JsonText, Node};
pub use name::is_device as is_windows_device_name;
pub use name::{ExportName, LengthUnit, Names};
pub use pages::{
    Account, ChatEntry, IndexPage, InfoRow, ListEntry, MenuItem, Profile, Story, chats_page, index_page, list_page,
    profile_page, stories_page,
};
pub use template::Template;
