#![forbid(unsafe_code)]

use telegram_pixel_buffer::{Format, Layout};

#[test]
fn swift_theme_average_colors() {
    for (width, height, bytes_per_row, rgb) in [
        (1, 1, 4, [133, 145, 154]),
        (2, 3, 11, [821, 787, 900]),
        (17, 7, 68, [15409, 14464, 15976]),
        (131, 43, 525, [716998, 729663, 711698]),
        (400, 800, 1600, [40792513, 40723579, 40752984]),
    ] {
        let layout = Layout { width, height, bytes_per_row, offset: 0, format: Format::Bgra8, opaque: false };
        let mut state = 1834919u64;
        let pixels: Vec<_> = (0..height * bytes_per_row)
            .map(|_| {
                state = state.wrapping_mul(6364136223846793005).wrapping_add(1);
                (state >> 32) as u8
            })
            .collect();
        assert_eq!(layout.wallpaper_rgb_sums(&pixels), Some(rgb), "{width} × {height}");
    }
}

#[test]
fn skips_offset_alpha_padding_and_tail() {
    let layout = Layout { width: 1, height: 2, bytes_per_row: 5, offset: 1, format: Format::Bgra8, opaque: false };
    let bytes = [99, 1, 2, 3, 0, 98, 10, 20, 30, 255, 97, 96];
    assert_eq!(layout.wallpaper_rgb_sums(&bytes), Some([33, 22, 11]));
    assert_eq!(Layout { opaque: true, ..layout }.wallpaper_rgb_sums(&bytes), Some([33, 22, 11]));
    assert_eq!(layout.wallpaper_rgb_sums(&bytes[..10]), None);
}

#[test]
fn rejects_invalid_layouts_and_other_formats() {
    let valid = Layout { width: 1, height: 2, bytes_per_row: 8, offset: 0, format: Format::Bgra8, opaque: false };
    for layout in [
        Layout { width: 0, ..valid },
        Layout { height: 0, ..valid },
        Layout { width: 3, ..valid },
        Layout { offset: usize::MAX, ..valid },
        Layout { width: usize::MAX, ..valid },
        Layout { bytes_per_row: usize::MAX, ..valid },
        Layout { format: Format::Rgba8, ..valid },
        Layout { format: Format::Rgba16, ..valid },
        Layout { format: Format::Rgba16Float, ..valid },
    ] {
        assert_eq!(layout.wallpaper_rgb_sums(&[0; 16]), None);
    }
}
