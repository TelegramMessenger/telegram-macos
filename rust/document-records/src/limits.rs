pub const INPUT_BYTES: usize = 64 << 20;
pub const REPLY_BYTES: usize = 96 << 20;
pub const PIXEL_BYTES: usize = 256 << 20;
pub const TEXT_UNITS: usize = 1 << 20;
pub const RUNS: usize = 16 << 10;
pub const MARKS: usize = 4096;
pub const SUBJECT_SIDE: u32 = 4096;
pub const PICTURE_SIDE: u32 = 8192;

pub const SHARED_TEXT_BYTES: usize = 2 << 20;
pub const SHARED_TEXT_UNITS: usize = 400_000;
pub const SHARED_RUNS: usize = 20_000;
pub const LINK_BYTES: usize = 8192;

pub const CONTACT_BYTES: usize = 256 << 10;
pub const CONTACT_REPLY_BYTES: usize = 256 << 10;
pub const CONTACT_UNITS: usize = 32 << 10;
pub const PHONE_UNITS: usize = 2048;
pub const CONTACT_CARDS: usize = 16;
pub const CONTACT_FIELDS: usize = 64;
pub const CONTACT_FIELDS_OF_A_KIND: usize = 16;

pub const WALLPAPER_BYTES: usize = 8 << 20;
pub const WALLPAPER_JSON_BYTES: usize = 2 << 20;
pub const WALLPAPER_SLOTS: usize = 4096;
