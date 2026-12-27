use std::hint::black_box;
use std::time::Instant;

use telegram_images::canvas::{Area, Canvas, Grid, Layout, Planes, Space};

#[derive(Clone, Copy)]
struct Case {
    name: &'static str,
    size: (usize, usize),
    columns: usize,
    cell: (usize, usize),
    orientation: usize,
    space: Space<'static>,
    has_alpha: bool,
    shrink: usize,
}

fn status(key: &str) -> usize {
    let text = std::fs::read_to_string("/proc/self/status").unwrap_or_default();
    let line = text.lines().find(|line| line.starts_with(key));
    line.and_then(|line| line.split_whitespace().nth(1)).and_then(|value| value.parse().ok()).unwrap_or(0)
}

fn run(case: &Case) {
    let (cell_width, cell_height) = case.cell;
    let half = (cell_width.div_ceil(2), cell_height.div_ceil(2));
    let luma: Vec<u8> = (0..cell_width * cell_height).map(|place| ((place * 7) >> 3) as u8).collect();
    let blue: Vec<u8> = (0..half.0 * half.1).map(|place| place as u8).collect();
    let red: Vec<u8> = (0..half.0 * half.1).map(|place| (place >> 5) as u8).collect();
    let tile = Planes {
        width: cell_width,
        height: cell_height,
        chroma_width: half.0,
        chroma_height: half.1,
        luma: &luma,
        blue: &blue,
        red: &red,
        matrix: 6,
        is_full_range: true,
    };
    let grid = Grid { cell_width, cell_height, columns: case.columns, matrix: None, is_full_range: None };
    let (width, height) = case.size;
    let layout = Layout {
        area: Area { x: 0, y: 0, width, height },
        colour: grid,
        alpha: case.has_alpha.then_some(grid),
        orientation: case.orientation,
    };
    let base = status("VmRSS");
    let mut size = 0;
    let mut times: Vec<f64> = (0..5)
        .map(|_| {
            let start = Instant::now();
            let tiles = vec![tile; case.columns];
            let (target_width, target_height) = (width / case.shrink, height / case.shrink);
            let mut canvas = Canvas::new(layout, target_width, target_height, true, case.space).expect("a canvas");
            while canvas.next().is_some() {
                assert!(canvas.draw(&tiles, &tiles, &mut || false));
            }
            size = black_box(canvas.finish()).expect("pixels").len();
            start.elapsed().as_secs_f64() * 1e3
        })
        .collect();
    times.sort_by(f64::total_cmp);
    let peak = status("VmHWM").saturating_sub(base) / 1024;
    println!("{} median {:.1} ms, peak +{peak} MiB, output {} MiB", case.name, times[2], size >> 20);
}

fn main() {
    let photo = Case {
        name: "grid12",
        size: (4032, 3024),
        columns: 8,
        cell: (512, 512),
        orientation: 1,
        space: Space::Srgb,
        has_alpha: false,
        shrink: 1,
    };
    let large = Case { name: "grid48", size: (8064, 6048), columns: 16, ..photo };
    let cases = [
        Case { name: "grid12", ..photo },
        Case { name: "grid12-turn90", orientation: 6, ..photo },
        Case { name: "grid12-turn180", orientation: 3, ..photo },
        Case { name: "grid12-mirror", orientation: 2, ..photo },
        Case { name: "grid12-p3", orientation: 6, space: Space::DisplayP3, ..photo },
        Case { name: "alpha12", columns: 1, cell: (4032, 3024), has_alpha: true, ..photo },
        Case { name: "grid12-shrunk", shrink: 4, ..photo },
        Case { name: "grid48", ..large },
        Case { name: "grid48-p3", orientation: 6, space: Space::DisplayP3, ..large },
    ];
    let wanted = std::env::args().nth(1);
    for case in cases.iter().filter(|case| wanted.as_deref().is_none_or(|name| name == case.name)) {
        run(case);
    }
}
