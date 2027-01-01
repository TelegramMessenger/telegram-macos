use std::cell::RefCell;
use std::collections::HashMap;
use telegram_images::previews::{
    BUILTIN_WALLPAPER_COLORS, Rect, WallpaperBackdrop, WallpaperCacheFormat, WallpaperLightDraw,
    builtin_wallpaper_layout, chat_wallpaper_layout, prepare_wallpaper_cache, size_aspect_filled, size_fitted,
    wallpaper_cache_format, wallpaper_cache_plan, wallpaper_preview_size,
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

#[test]
fn wallpaper_geometry_and_layouts_match_rules() {
    assert_eq!(size_fitted((1200.0, 800.0), (640.0, 640.0)), (640.0, 427.0));
    assert_eq!(size_fitted((300.0, 1200.0), (640.0, 640.0)), (160.0, 640.0));
    assert_eq!(size_aspect_filled((1040.0, 1580.0), (600.0, 600.0)), (600.0, 912.0));
    assert_eq!(wallpaper_preview_size(0, (0.0, 0.0)), Some((600.0, 912.0)));
    assert_eq!(wallpaper_preview_size(1, (200.0, 400.0)), Some((264.0, 400.0)));
    assert_eq!(wallpaper_preview_size(2, (1280.0, 960.0)), Some((640.0, 480.0)));
    assert_eq!(wallpaper_preview_size(3, (300.0, 600.0)), Some((15.0, 30.0)));
    assert_eq!(wallpaper_preview_size(9, (10.0, 10.0)), None);

    let builtin = builtin_wallpaper_layout((400.0, 800.0), (200.0, 200.0), (200.0, 400.0), 2.0);
    assert_eq!(builtin.rect, Rect { x: 0.0, y: -100.0, width: 200.0, height: 400.0 });
    assert_eq!(builtin.gradient_size, (15.0, 30.0));
    assert_eq!(builtin.colors, BUILTIN_WALLPAPER_COLORS);
    assert_eq!(builtin.opacity, 0.25);

    let dark = chat_wallpaper_layout(true, false, true, 3, (320.0, 480.0), (320.0, 480.0), (320.0, 480.0), (400.0, 800.0), 2.0);
    assert!(dark.draw_dark_mask);
    assert_eq!(dark.dark_rect, Rect { x: 0.0, y: -80.0, width: 320.0, height: 640.0 });
    assert_eq!(dark.backdrop, WallpaperBackdrop::Mesh);
    assert_eq!(dark.mesh_size, (20.0, 30.0));
    assert_eq!(dark.light_draw, WallpaperLightDraw::None);

    let light = chat_wallpaper_layout(false, false, true, 2, (320.0, 480.0), (320.0, 480.0), (319.5, 480.0), (400.0, 800.0), 2.0);
    assert!(!light.draw_dark_mask);
    assert_eq!(light.backdrop, WallpaperBackdrop::Linear);
    assert_eq!(light.light_draw, WallpaperLightDraw::SoftLight);
    assert_eq!(light.light_rect, Rect { x: 0.0, y: 0.0, width: 320.0, height: 480.0 });

    let pattern_only = chat_wallpaper_layout(false, true, true, 1, (100.0, 100.0), (100.0, 100.0), (80.0, 80.0), (80.0, 80.0), 1.0);
    assert!(!pattern_only.draw_dark_mask);
    assert_eq!(pattern_only.backdrop, WallpaperBackdrop::None);
    assert_eq!(pattern_only.light_draw, WallpaperLightDraw::Plain);
    assert_eq!(pattern_only.light_rect, Rect { x: 10.0, y: 10.0, width: 80.0, height: 80.0 });
}
