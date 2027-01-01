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
