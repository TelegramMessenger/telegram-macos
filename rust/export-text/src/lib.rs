#![forbid(unsafe_code)]

mod assets;
mod bodies;
mod download;
mod escape;
mod instant_page;
mod json;
mod name;
mod number;
mod pages;
mod parts;
mod steps;
mod template;

pub use assets::{Colors, script, style, userpic};
pub use bodies::rich::{CaptionRanges, RichPage, RichRanges, rich_bodies, single_rich_body};
pub use bodies::{
    BodyFormat, BodyPage, BodyRanges, ChatStream, chat_footer, chat_header, chat_json, chat_media, chat_message, chat_page,
    chat_service, is_allowed_href, message_bodies, single_message_html, single_message_runs,
};
pub use escape::{Marks, escape};
pub use instant_page::{
    Article, Block, Caption, Cell, ItemBody, ListItem, RichText, TextStyle, instant_page_html, instant_page_text,
    plain_text,
};
pub use json::{JsonText, Node};
pub use name::is_device as is_windows_device_name;
pub use download::{
    AutoDownloadRule, PreparedDownloadName, SavedFileVerdict, SystemKind, auto_download_allowed,
    can_open_risky_extension, clamp_downloaded_timestamp, download_candidate, finish_download_name,
    is_danger_auto_download_extension, is_document, is_plain_extension, is_preview_warning_extension,
    is_risky_file_extension, is_risky_for_linux, is_risky_for_system, is_risky_for_windows, neutral_suffix,
    path_extension, path_starts_with, prepare_download_name, resolve_download_name, restore_folder_parents,
    saved_file_verdict, windows_component,
};
pub use name::{ExportName, LengthUnit, Names};
pub use pages::{
    Account, ChatEntry, IndexPage, InfoRow, ListEntry, MenuItem, Profile, Story, chats_page, index_page, list_page,
    profile_page, stories_page,
};
pub use steps::{EarlierPage, ExportEffect, ExportSelection, ExportState, ExportStep, ExportUpdate, MessageOrder};
pub use template::Template;
