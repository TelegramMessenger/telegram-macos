#![forbid(unsafe_code)]

mod action;
mod address;
mod outside;
mod query;
mod scheme;
mod send_grams;
mod settings;
mod text;
mod wallpaper;
mod web;
mod wire;

pub use action::Action;
pub use address::{Address, SITES, telegram_address, without_subdomain};
pub use outside::outside_address;
pub use query::Query;
pub use scheme::scheme_link;
pub use send_grams::SendGrams;
pub use settings::Settings;
pub use wallpaper::Wallpaper;
pub use web::web_link;
pub use wire::{encode_address, encode_link, encode_query, fields};

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Options {
    pub has_context: bool,
    pub has_open_info: bool,
    pub has_source: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Named {
    Theme,
    Invoice,
    Folder,
    Gift,
    BusinessLink,
    Nft,
    JoinCall,
    Auction,
    AddStyle,
    JoinChat,
    Localization,
    LoginCode,
    OAuth,
    Boost,
    UnsupportedScheme,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Link {
    Nothing,
    External { confirms: bool },
    Named(Named, String),
    Resolved { name: String, post: Option<i32>, opens_profile: bool, action: Option<Action> },
    Comments { name: String, thread: i32, comment: Option<i32> },
    Topic { name: String, thread: i32, comment: Option<i32> },
    InviteBot { name: String, start: Option<Action>, rights: Option<String>, is_channel: bool },
    Share { url: String, text: Option<String> },
    Stickers { set: String, is_emoji: bool },
    ConfirmPhone { phone: String, hash: String },
    Proxy { address: String, has_secret: bool },
    LegacyPassport,
    Passport { bot: i64, scope: String, callback: Option<String>, key: String, nonce: String, is_modern: bool },
    Wallpaper(Wallpaper),
    SendGrams(SendGrams),
    Settings(Settings),
    Premium { referrer: Option<String> },
    RestorePurchase,
    Multigift,
    Stars { is_ton: bool },
    Dictator,
    Story { name: String, story: i32 },
    TopUp { amount: i64, purpose: String },
    GiftMarket { address: String },
    CreateBot { manager: String, bot: String, title: Option<String> },
    PaidToken { name: String, token: String },
    Peer { peer: i64, is_group: bool, message: Option<i32>, opens_chat: bool },
    BotInvite { name: String },
    Contact { token: String, free: Option<String> },
}

pub(crate) const PRIVATE_PEER: &str = "_private_";

pub(crate) const SLUG_ROUTES: [(&str, &str, bool, Named); 9] = [
    ("addtheme", "addtheme", true, Named::Theme),
    ("invoice", "invoice", true, Named::Invoice),
    ("addlist", "addlist", true, Named::Folder),
    ("giftcode", "giftcode", false, Named::Gift),
    ("message", "m", false, Named::BusinessLink),
    ("nft", "nft", false, Named::Nft),
    ("call", "call", false, Named::JoinCall),
    ("stargift_auction", "auction", false, Named::Auction),
    ("addstyle", "addstyle", false, Named::AddStyle),
];
