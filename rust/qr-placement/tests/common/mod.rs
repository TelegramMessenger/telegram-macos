use telegram_particles::emoji_pattern::Set;
use telegram_particles::gift_pattern::{Frame, Moment, Motion, Placement, place};
use telegram_qr_placement::*;

pub type Answer = (&'static str, Vec<f64>);

#[derive(Default)]
pub struct Runner {
    page: Page,
}

pub fn numbers<'a>(words: impl Iterator<Item = &'a str>) -> Vec<f64> {
    words
        .map(|word| if word == "nan" { f64::NAN } else { f64::from_bits(u64::from_str_radix(word, 16).unwrap()) })
        .collect()
}

pub fn answer(a: &[f64]) -> Vec<f64> {
    let (screen, size, canvas) = ([a[0], a[1]], [a[2], a[3]], [a[4], a[5]]);
    let (p, t) = ([a[7], a[8]], a[9]);
    let placed = card(screen, a[6] > 1.0);
    let r = Rect { origin: std::array::from_fn(|i| placed.origin[i] + (placed.size[i] - size[i]) * 0.5), size };
    let c = r.export(canvas, screen);
    let q = c.map(p, &r);
    let mut tilt = Tilt::default();
    tilt.point(Some(p), screen);
    let v = tilt.step();
    let mut drag = Drag::default();
    let mut pan = Pan::default();
    drag.move_to([0.0; 2], false, 0.0, &mut pan);
    drag.move_to(p, false, 0.02, &mut pan);
    drag.move_to(p, true, a[10], &mut pan);
    let mut d = Drift::default();
    for time in [0.0, a[10]] {
        let sample = Sample { time, path: d.path(time), flow: d.flow(time, v) };
        d.record(sample);
    }
    let sample = d.sample(t);
    let active = [u8::from(pan.is_active(t)).into(), sample.time];
    [r.origin, c.origin, c.size, q, v, pan.offset(t), pan.stretch(t), active, sample.path, sample.flow].concat()
}

pub fn placed(n: &[f64]) -> Vec<Answer> {
    let moments = n[11..].as_chunks::<4>().0;
    let moment = |[x, y, right, down]: [f64; 4]| Moment { path: [x, y], flow: [right, down] };
    let motion = |start: usize| Motion {
        now: moment(moments[start]),
        past: std::array::from_fn(|i| moment(moments[start + 1 + i])),
    };
    shown(place(&Frame {
        size: [n[0], n[1]],
        reveal_center: [n[2], n[3]],
        time: n[4],
        born_at: n[5],
        shown_at: (!n[6].is_nan()).then_some(n[6]),
        offset: [n[7], n[8]],
        tilt: [n[9], n[10]],
        symbols: motion(0),
        models: motion(9),
    }))
}

fn shown(placement: Option<Placement>) -> Vec<Answer> {
    let Placement { symbols, models } = placement.unwrap();
    let mut answers = vec![("gifts", vec![symbols.len() as f64, models.len() as f64])];
    answers.extend(symbols.iter().map(|s| {
        let shine = s.shine.map_or(-1.0, f64::from);
        ("symbol", vec![s.key as f64, s.point[0], s.point[1], s.scale, s.degrees, s.opacity.into(), shine])
    }));
    answers.extend(models.iter().map(|m| {
        ("model", vec![m.key as f64, m.point[0], m.point[1], m.scale, m.degrees, m.opacity.into(), m.group.into()])
    }));
    answers
}

impl Runner {
    pub fn run(&mut self, line: &str) -> Vec<Answer> {
        let mut words = line.split(' ');
        let (name, a) = (words.next().unwrap(), numbers(words));
        let page = &mut self.page;
        let active = |page: &Page, time| vec![("active", vec![u8::from(page.is_active(time)).into()])];
        let view = |a: &[f64]| View { size: [a[0], a[1]], reveal_center: [a[2], a[3]], time: a[4], born_at: a[5] };
        match name {
            "new" => *page = Page::default(),
            "drag" => {
                page.drag([a[0], a[1]], a[2] != 0.0, a[3]);
                return active(page, a[3]);
            }
            "point" => page.tilt.point((a[4] != 0.0).then_some([a[0], a[1]]), [a[2], a[3]]),
            "tilt" => _ = page.tilt.step(),
            "active" => return active(page, a[0]),
            "mesh" => {
                let Rect { origin: [x, y], size: [width, height] } = page.mesh([a[0], a[1]], a[2]).unwrap();
                return vec![("mesh", vec![x, y, width, height])];
            }
            "gifts" => return shown(page.gifts(&view(&a), (!a[6].is_nan()).then_some(a[6]))),
            "emoji" => return emoji(page, &view(&a), &a[7..]),
            "export" => return export(&a),
            _ => panic!("{line}"),
        }
        Vec::new()
    }
}

fn emoji(page: &mut Page, view: &View, mut lists: &[f64]) -> Vec<Answer> {
    let mut sets = Vec::new();
    while let [at, count, rest @ ..] = lists {
        let (files, rest) = rest.split_at(*count as usize);
        sets.push(Set { at: *at, files: files.iter().map(|file| *file as i64).collect() });
        lists = rest;
    }
    let placed = page.emoji(view, &sets).unwrap();
    let mut answers = vec![("emoji", vec![placed.len() as f64])];
    answers.extend(placed.iter().zip(0..).map(|(emoji, number)| {
        let [set, index] = emoji.file.map_or([-1.0; 2], |file| file.map(f64::from));
        let (row, column) = (emoji.key >> 32, emoji.key as i32);
        let ([x, y], opacity) = (emoji.point, emoji.opacity.into());
        let place = [set, index, x, y, emoji.scale, emoji.degrees, opacity, emoji.group.into()];
        ("sprite", [[number.into(), row as f64, column.into()].as_slice(), &place].concat())
    }));
    answers
}

fn export(a: &[f64]) -> Vec<Answer> {
    let screen_card = card([a[2], a[3]], a[4] != 0.0);
    let export = Export::new([a[0], a[1]], [a[2], a[3]], screen_card);
    let sprites = export.emoji(a[5] as usize).unwrap();
    let rect = |Rect { origin: [x, y], size: [width, height] }: Rect| [x, y, width, height];
    let around = [export.scale, export.center[0], export.center[1]];
    let head = [rect(export.card).as_slice(), &around, &rect(screen_card)].concat();
    let mut answers = vec![("card", head), ("export", vec![sprites.len() as f64])];
    answers.extend(sprites.iter().zip(0..).map(|(sprite, number)| {
        let Picture::Emoji(index) = sprite.picture else { panic!("not an emoji") };
        let ([x, y], group) = (sprite.center, sprite.group.into());
        ("sprite", vec![number.into(), index.into(), x, y, sprite.side, sprite.degrees, sprite.opacity, group])
    }));
    answers
}
