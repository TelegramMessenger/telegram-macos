use std::cell::RefCell;
use std::collections::HashMap;
use telegram_images::previews::{
    WallpaperCacheFormat, prepare_wallpaper_cache, wallpaper_cache_format, wallpaper_cache_plan,
};

struct Cache {
    files: RefCell<HashMap<String, Vec<u8>>>,
    events: RefCell<Vec<&'static str>>,
}

impl Cache {
    fn new() -> Self {
        Self { files: RefCell::new(HashMap::new()), events: RefCell::new(Vec::new()) }
    }

    fn visit(&self, source: Option<Vec<u8>>, dark_result: Option<Vec<u8>>) {
        let light = "wall_isDark__0.png";
        let dark = "wall_isDark__1.png";
        prepare_wallpaper_cache(
            light,
            dark,
            |path| self.files.borrow().contains_key(path),
            || {
                self.events.borrow_mut().push("source");
                source
            },
            |path| {
                self.events.borrow_mut().push("read");
                self.files.borrow().get(path).cloned()
            },
            |data, path| {
                self.events.borrow_mut().push(if path == light { "write light" } else { "write dark" });
                self.files.borrow_mut().insert(path.to_owned(), data.to_vec());
            },
            |path| {
                self.events.borrow_mut().push("normalize");
                if self.files.borrow().contains_key(path) {
                    self.files.borrow_mut().insert(path.to_owned(), vec![2]);
                }
            },
            |image| {
                assert_eq!(image, [2]);
                self.events.borrow_mut().push("decode");
                dark_result
            },
        );
    }
}

#[test]
fn cache_miss_normalizes_before_reading_and_cache_hit_does_not_decode() {
    let cache = Cache::new();
    cache.visit(Some(vec![1]), Some(vec![3]));
    assert_eq!(*cache.events.borrow(), ["source", "write light", "normalize", "read", "decode", "write dark"]);
    assert_eq!(cache.files.borrow().get("wall_isDark__1.png").map(Vec::as_slice), Some(&[3][..]));
    cache.events.borrow_mut().clear();
    cache.visit(None, Some(vec![3]));
    assert_eq!(*cache.events.borrow(), ["normalize"]);
    assert_eq!(cache.files.borrow().get("wall_isDark__1.png").map(Vec::as_slice), Some(&[3][..]));
}

#[test]
fn missing_input_and_failed_render_do_not_create_or_replace_cache() {
    let cache = Cache::new();
    cache.visit(None, Some(vec![3]));
    assert_eq!(*cache.events.borrow(), ["source", "normalize", "read"]);
    assert!(cache.files.borrow().is_empty());
    cache.events.borrow_mut().clear();
    cache.visit(Some(vec![1]), None);
    assert!(!cache.files.borrow().contains_key("wall_isDark__1.png"));
    cache.events.borrow_mut().clear();
    cache.visit(Some(vec![1]), Some(vec![3]));
    assert_eq!(*cache.events.borrow(), ["normalize", "read", "decode", "write dark"]);
    cache.files.borrow_mut().remove("wall_isDark__0.png");
    cache.events.borrow_mut().clear();
    cache.visit(Some(vec![1]), Some(vec![3]));
    assert_eq!(*cache.events.borrow(), ["source", "write light", "normalize"]);
}

#[test]
fn float_wins_over_pattern_and_photo_formats() {
    assert_eq!(wallpaper_cache_format(false, false), WallpaperCacheFormat::Jpeg);
    assert_eq!(wallpaper_cache_format(true, false), WallpaperCacheFormat::Png);
    for pattern in [false, true] {
        assert_eq!(wallpaper_cache_format(pattern, true), WallpaperCacheFormat::Tiff);
    }
}

#[test]
fn wallpaper_cache_plan_builds_paths_and_overlay() {
    let plain = wallpaper_cache_plan("/w", "res", "_s", None, 1, None);
    assert_eq!(plain.light_path, "/w/res_s_isDark__0.png");
    assert_eq!(plain.dark_path, "/w/res_s_isDark__1.png");
    assert!(!plain.is_pattern);
    assert!(!plain.apply_overlay);
    assert_eq!(plain.overlay_opacity, 1.0);

    let pattern = wallpaper_cache_plan("/w", "res", "_p", Some("gift1"), 2, Some(-40));
    assert_eq!(pattern.light_path, "/w/res_p_isDark__0-gift1.png");
    assert_eq!(pattern.dark_path, "/w/res_p_isDark__1-gift1.png");
    assert!(pattern.is_pattern);
    assert!(pattern.apply_overlay);
    assert!((pattern.overlay_opacity - 0.6).abs() < 1e-12);
}
