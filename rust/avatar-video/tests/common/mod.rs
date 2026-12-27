use std::fmt::Write;
use telegram_avatar_video::{
    Argument, Command, Crop, FrameSequence, Geometry, Image, ImageLookup, Kind, PreviewReply, Rect, Requests, Size,
    Transform, Trim, VideoRange,
};

fn bits(x: f64) -> String {
    if x.is_nan() { "n".into() } else { format!("{:x}", x.to_bits()) }
}

fn optional(x: Option<f64>) -> String {
    x.map_or_else(|| "-".into(), bits)
}

fn geometry(g: Option<Geometry>) -> String {
    let Some(g) = g else { return "-".into() };
    let t = g.transform;
    [g.size.width, g.size.height, t.m11, t.m12, t.m21, t.m22, t.tx, t.ty].map(bits).join(",")
}

#[derive(Clone, Copy)]
enum Arg {
    Number(f64),
    Flag(bool),
    Square(f64, f64, f64),
    View(f64, f64),
    Null,
}

impl Argument for Arg {
    fn as_int(&self) -> Option<i64> {
        self.as_double().map(|n| n as i64)
    }
    fn as_double(&self) -> Option<f64> {
        match self {
            Self::Number(x) => Some(*x),
            _ => None,
        }
    }
    fn is_truthy(&self) -> bool {
        matches!(self, Self::Flag(true))
    }
    fn field(&self, name: &str) -> Option<f64> {
        match (*self, name) {
            (Self::Square(x, _, _), "x")
            | (Self::Square(_, x, _), "y")
            | (Self::Square(_, _, x), "side")
            | (Self::View(x, _), "width")
            | (Self::View(_, x), "height") => Some(x),
            _ => None,
        }
    }
}

fn command(i: usize, a: &[f64]) -> String {
    use Arg::*;
    let square = Square(a[0], a[1], a[2]);
    let view = View(a[3], a[4]);
    let (start, end, flag) = (Number(a[5]), Number(a[6]), Flag((i / 6).is_multiple_of(2)));
    let (id, tile) = (Number((i % 11) as f64 - 1.0), Number(a[7]));
    let frame = if (i / 6).is_multiple_of(3) { Null } else { Number(a[8]) };
    let (name, mut args) = match i % 6 {
        0 => ("playback", vec![start, end, frame, flag]),
        1 => ("thumbnails", vec![square, view, id, tile]),
        2 => ("preview", vec![id, frame, square, view, start, end, tile, flag]),
        3 => ("export", vec![id, square, view, start, end, frame]),
        4 => ("stop", vec![]),
        _ => ("other", vec![]),
    };
    if i.is_multiple_of(7) {
        args.pop();
    }
    if i.is_multiple_of(13) && !args.is_empty() {
        let index = i % args.len();
        args[index] = Null;
    }
    let crop_info = |c: Crop| {
        let mut req = Requests::default();
        let old = req.begin_thumbnails(c).unwrap();
        let play = req.begin(Kind::Playback).unwrap();
        if i.is_multiple_of(5) {
            req.stop().unwrap();
        }
        let fields = [c.rect.x, c.rect.y, c.rect.size.width, c.view.width, c.view.height].map(bits).join(",");
        format!(
            "{fields}:{},{},{},{},{}",
            req.needs_thumbnails(c),
            req.is_latest(old, Kind::Thumbnails),
            req.is_latest(play, Kind::Playback),
            req.begin(Kind::Preview).unwrap(),
            req.next_revision().unwrap()
        )
    };
    let trim_info = |t: Trim| [bits(t.start), bits(t.end), optional(t.playhead(a[8], a[9]))].join(",");
    match Command::parse(name, &args).unwrap() {
        Some(Command::Playback { trim, position, playing }) => {
            format!("p {} {} {playing}", trim_info(trim), bits(position))
        }
        Some(Command::Thumbnails { crop, count, tile }) => format!("t {} {count} {}", crop_info(crop), bits(tile)),
        Some(Command::Preview { request, frame, crop, trim, small, animated }) => format!(
            "v {request} {} {} {} {} {animated}",
            optional(frame),
            crop_info(crop),
            trim_info(trim),
            bits(small)
        ),
        Some(Command::Export { request, crop, trim, frame }) => {
            format!("e {request} {} {} {}", crop_info(crop), trim_info(trim), optional(frame))
        }
        Some(Command::Stop) => "s".into(),
        None => "-".into(),
    }
}

pub fn answer(line: &str) -> String {
    let mut fields = line.split_ascii_whitespace();
    let kind = fields.next().unwrap();
    let i: usize = fields.next().unwrap().parse().unwrap();
    if kind == "F" {
        let mut number = || fields.next().unwrap().parse::<i64>().unwrap();
        let Some(seq) = FrameSequence::new(number() as i32, number() as i32, number()) else { return "-".into() };
        let mut result = format!("{},{}", seq.duration().ticks, seq.duration().timescale);
        for f in seq.take(4) {
            write!(result, " {},{},{},{}", f.source, f.time.ticks, f.time.timescale, f.progress.to_bits()).unwrap();
        }
        return result;
    }
    let a: Vec<_> = fields.map(|p| f64::from_bits(u64::from_str_radix(p, 16).unwrap())).collect();
    match kind {
        "R" => {
            let Some(r) =
                VideoRange::new(a[0], Trim { start: a[1], end: a[2] }, (!i.is_multiple_of(3)).then_some(a[3]))
            else {
                return "-".into();
            };
            format!(
                "{} {} {} {} {} {} {}",
                r.start_ticks,
                r.end_ticks,
                r.thumbnail_ticks,
                optional(r.key_frame),
                bits(r.start()),
                bits(r.end()),
                bits(r.thumbnail_time())
            )
        }
        "G" => {
            let size = |n: usize| Size { width: a[n], height: a[n + 1] };
            let g =
                Geometry::new(size(0), Transform { m11: a[2], m12: a[3], m21: a[4], m22: a[5], tx: a[6], ty: a[7] });
            let cropped = g.and_then(|g| g.cropped(Rect { x: a[8], y: a[9], size: size(10) }, size(12)));
            format!("{} {}", geometry(g), geometry(cropped))
        }
        "C" => {
            let replies = PreviewReply::received(i % 3 != 1, i.is_multiple_of(2))
                .iter()
                .map(|r| {
                    let (name, flag) = r.event();
                    format!("{name}={flag}")
                })
                .collect::<Vec<_>>()
                .join(",");
            let name = [
                "videoAvatar:cover",
                "videoAvatar:coverSmall",
                "a:::thumb:+1",
                "videoAvatar:thumb:-1",
                "a:",
                ":a:x",
                "videoAvatar:thumb:2:more",
                "videoAvatar:thumb:90000000000000000000",
            ][i % 8];
            let found = ImageLookup::named(name, 3).unwrap();
            let index = match found.image {
                Some(Image::Cover) => 3,
                Some(Image::SmallCover) => 4,
                Some(Image::Thumbnail(Some(n))) => n as i64,
                _ => -1,
            };
            let animated = found.image.map_or_else(|| "-".into(), |image| image.animated().to_string());
            format!("{} {replies} {} {index} {animated}", command(i, &a), found.handles)
        }
        _ => unreachable!(),
    }
}
