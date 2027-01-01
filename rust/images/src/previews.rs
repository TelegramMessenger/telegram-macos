#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum WallpaperCacheFormat {
    Png = 0,
    Jpeg = 1,
    Tiff = 2,
}

#[derive(Clone, Debug, PartialEq)]
pub struct WallpaperCachePlan {
    pub light_path: String,
    pub dark_path: String,
    pub is_pattern: bool,
    pub apply_overlay: bool,
    pub overlay_opacity: f64,
}

pub fn wallpaper_cache_format(is_pattern: bool, floating_point: bool) -> WallpaperCacheFormat {
    if floating_point {
        WallpaperCacheFormat::Tiff
    } else if is_pattern {
        WallpaperCacheFormat::Png
    } else {
        WallpaperCacheFormat::Jpeg
    }
}

pub fn wallpaper_cache_plan(
    directory: &str,
    resource_id: &str,
    settings_value: &str,
    gift_slug: Option<&str>,
    color_count: u32,
    intensity: Option<i32>,
) -> WallpaperCachePlan {
    let base = format!("{directory}/{resource_id}{settings_value}_isDark__");
    let suffix = match gift_slug {
        Some(slug) => format!("-{slug}.png"),
        None => ".png".to_owned(),
    };
    let light_path = format!("{base}0{suffix}");
    let dark_path = format!("{base}1{suffix}");
    let is_pattern = color_count > 1;
    let raw_intensity = f64::from(intensity.unwrap_or(0).unsigned_abs()) / 100.0;
    let apply_overlay = is_pattern || raw_intensity > 0.0;
    let overlay_opacity = 1.0 - raw_intensity;
    WallpaperCachePlan { light_path, dark_path, is_pattern, apply_overlay, overlay_opacity }
}

pub const WALLPAPER_DIMENSIONS: (f64, f64) = (1040.0, 1580.0);
pub const BUILTIN_WALLPAPER_COLORS: [u32; 4] = [0xdbddbb, 0x6ba587, 0xd5d88d, 0x88b884];
pub const BUILTIN_WALLPAPER_OPACITY: f64 = 0.25;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum WallpaperBackdrop {
    None = 0,
    Solid = 1,
    Linear = 2,
    Mesh = 3,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum WallpaperLightDraw {
    None = 0,
    Plain = 1,
    SoftLight = 2,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct BuiltinWallpaperLayout {
    pub rect: Rect,
    pub gradient_size: (f64, f64),
    pub colors: [u32; 4],
    pub opacity: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ChatWallpaperLayout {
    pub draw_dark_mask: bool,
    pub dark_rect: Rect,
    pub backdrop: WallpaperBackdrop,
    pub mesh_size: (f64, f64),
    pub light_draw: WallpaperLightDraw,
    pub light_rect: Rect,
}

pub fn size_fitted(size: (f64, f64), limit: (f64, f64)) -> (f64, f64) {
    let (mut w, mut h) = size;
    if w > limit.0 {
        h = (h * limit.0 / w.max(1.0)).ceil();
        w = limit.0;
    }
    if h > limit.1 {
        w = (w * limit.1 / h.max(1.0)).ceil();
        h = limit.1;
    }
    (w, h)
}

pub fn size_aspect_filled(size: (f64, f64), target: (f64, f64)) -> (f64, f64) {
    let scale = (target.0 / size.0.max(1.0)).max(target.1 / size.1.max(1.0));
    ((size.0 * scale).ceil(), (size.1 * scale).ceil())
}

pub fn snap_to_bounding(size: (f64, f64), bounding: (f64, f64)) -> (f64, f64) {
    let w = if (size.0 - bounding.0).abs() <= 1.0 { bounding.0 } else { size.0 };
    let h = if (size.1 - bounding.1).abs() <= 1.0 { bounding.1 } else { size.1 };
    (w, h)
}

pub fn floor_to_screen_pixels(scale: f64, value: f64) -> f64 {
    (value * scale).floor() / scale
}

pub fn centered_in_bounding(size: (f64, f64), bounding: (f64, f64), scale: f64) -> Rect {
    Rect {
        x: floor_to_screen_pixels(scale, (bounding.0 - size.0) / 2.0),
        y: floor_to_screen_pixels(scale, (bounding.1 - size.1) / 2.0),
        width: size.0,
        height: size.1,
    }
}

pub fn focus_rect(bounds_size: (f64, f64), size: (f64, f64)) -> Rect {
    Rect {
        x: ((bounds_size.0.abs() - size.0) / 2.0).round(),
        y: ((bounds_size.1.abs() - size.1) / 2.0).round(),
        width: size.0,
        height: size.1,
    }
}

pub fn builtin_wallpaper_layout(
    image_size: (f64, f64),
    bounding_size: (f64, f64),
    drawing_size: (f64, f64),
    scale: f64,
) -> BuiltinWallpaperLayout {
    let filled = size_aspect_filled(image_size, bounding_size);
    let snapped = snap_to_bounding(filled, bounding_size);
    BuiltinWallpaperLayout {
        rect: centered_in_bounding(snapped, bounding_size, scale),
        gradient_size: size_fitted(drawing_size, (30.0, 30.0)),
        colors: BUILTIN_WALLPAPER_COLORS,
        opacity: BUILTIN_WALLPAPER_OPACITY,
    }
}

pub fn wallpaper_preview_size(mode: u8, size: (f64, f64)) -> Option<(f64, f64)> {
    match mode {
        0 => Some(size_aspect_filled(WALLPAPER_DIMENSIONS, (600.0, 600.0))),
        1 => Some(size_aspect_filled(WALLPAPER_DIMENSIONS, size)),
        2 => Some(size_fitted(size, (640.0, 640.0))),
        3 => Some(size_fitted(size, (30.0, 30.0))),
        _ => None,
    }
}

pub fn chat_wallpaper_layout(
    is_dark: bool,
    draw_pattern_only: bool,
    has_image: bool,
    color_count: u8,
    bounds_size: (f64, f64),
    bounding_size: (f64, f64),
    image_arg_size: (f64, f64),
    image_size: (f64, f64),
    scale: f64,
) -> ChatWallpaperLayout {
    let draw_dark_mask = !draw_pattern_only && is_dark && has_image;
    let dark_rect = if draw_dark_mask {
        focus_rect(bounds_size, size_aspect_filled(image_size, bounds_size))
    } else {
        Rect { x: 0.0, y: 0.0, width: 0.0, height: 0.0 }
    };
    let backdrop = if draw_pattern_only || color_count == 0 {
        WallpaperBackdrop::None
    } else if color_count == 1 {
        WallpaperBackdrop::Solid
    } else if color_count == 2 {
        WallpaperBackdrop::Linear
    } else {
        WallpaperBackdrop::Mesh
    };
    let mesh_size = size_fitted(bounds_size, (30.0, 30.0));
    let light_draw = if !has_image || is_dark {
        WallpaperLightDraw::None
    } else if draw_pattern_only {
        WallpaperLightDraw::Plain
    } else {
        WallpaperLightDraw::SoftLight
    };
    let light_rect = if light_draw != WallpaperLightDraw::None {
        centered_in_bounding(snap_to_bounding(image_arg_size, bounding_size), bounding_size, scale)
    } else {
        Rect { x: 0.0, y: 0.0, width: 0.0, height: 0.0 }
    };
    ChatWallpaperLayout { draw_dark_mask, dark_rect, backdrop, mesh_size, light_draw, light_rect }
}

pub fn prepare_wallpaper_cache<E, S, R, W, N, M>(
    light: &str,
    dark: &str,
    mut exists: E,
    source: S,
    read: R,
    mut write: W,
    normalize: N,
    make_dark: M,
) where
    E: FnMut(&str) -> bool,
    S: FnOnce() -> Option<Vec<u8>>,
    R: FnOnce(&str) -> Option<Vec<u8>>,
    W: FnMut(&[u8], &str),
    N: FnOnce(&str),
    M: FnOnce(&[u8]) -> Option<Vec<u8>>,
{
    if !exists(light)
        && let Some(original) = source()
    {
        write(&original, light);
    }
    normalize(light);
    if exists(dark) {
        return;
    }
    let Some(light_data) = read(light) else { return };
    let Some(dark_data) = make_dark(&light_data) else { return };
    write(&dark_data, dark);
}
