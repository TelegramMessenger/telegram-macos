use super::pictures::{PICTURES, Source, TOKENS, one, picture};
use telegram_svg::color::{ColorPicture, Limits, Name, Tree};

pub struct Case {
    pub limits: Option<Limits>,
    pub scale: f64,
    pub data: Vec<u8>,
}

impl Case {
    pub fn sized(data: impl Into<Vec<u8>>, side: f64) -> Self {
        let data = data.into();
        let size = ColorPicture::read(data.clone()).ok().and_then(|picture| picture.size);
        let scale = size.map_or(1.0, |[width, height]| side / f64::from(width.max(height)));
        Self { limits: None, scale, data }
    }

    fn is_recorded(&self) -> bool {
        let is_sized = ColorPicture::read(self.data.clone()).map_or(true, |picture| picture.size.is_some());
        is_sized && !self.needs_functions_of_the_system()
    }

    fn needs_functions_of_the_system(&self) -> bool {
        let Ok(tree) = Tree::read(self.data.clone()) else {
            return false;
        };
        let has = |value: &[u8], words: &[&[u8]]| {
            words.iter().any(|word| value.windows(word.len()).any(|part| part.eq_ignore_ascii_case(word)))
        };
        let needs = |name, value: &[u8]| match name {
            Name::D => has(value, &[b"a"]),
            Name::StrokeLineCap | Name::StrokeLineJoin => has(value, &[b"round"]),
            Name::StrokeWidth | Name::StrokeDashArray | Name::StrokeDashOffset => has(value, &[b"e"]),
            _ => has(value, &[b"rota", b"skew"]),
        };
        (0..tree.elements().len()).any(|index| {
            let declarations = tree.declarations(index, |_| true).unwrap_or_default();
            tree.attributes(index).iter().any(|it| needs(it.name, tree.text(it.value())))
                || declarations.iter().any(|it| needs(it.name, tree.text(it.value())))
        })
    }

    pub fn frame(&self) -> Vec<u8> {
        let limits = self.limits.unwrap_or(Limits { work: 0, bytes: 0 });
        let mut result = (limits.work as u64).to_le_bytes().to_vec();
        result.extend((limits.bytes as u64).to_le_bytes());
        result.extend(self.scale.to_le_bytes());
        result.extend((self.data.len() as u32).to_le_bytes());
        result.extend(&self.data);
        result
    }
}

pub type Group = (&'static str, Vec<Case>);

pub fn recorded() -> Vec<Group> {
    let mut random = Source::new(3, false);
    let mut group = |name, count, make: fn(&mut Source) -> Case| {
        let cases = std::iter::repeat_with(|| make(&mut random)).filter(Case::is_recorded).take(count).collect();
        (name, cases)
    };
    vec![
        ("pictures", pictures()),
        ("sizes", sizes()),
        ("extreme", extreme()),
        ("layers", with_many_layers()),
        ("budgets", budgets()),
        ("effects", with_many_effects()),
        group("ordinary", 2400, ordinary),
        group("damaged", 800, damaged),
        group("limited", 400, limited),
    ]
}

pub fn random(seed: u64, count: usize) -> Vec<Case> {
    let mut random = Source::new(seed, true);
    (0..count).map(|index| if index % 4 != 3 { ordinary(&mut random) } else { damaged(&mut random) }).collect()
}

fn side(random: &mut Source) -> f64 {
    match random.below(60) {
        0..=5 => 100.0 + random.below(1000) as f64 / 4.0,
        6..=25 => 16.0,
        _ => 64.0,
    }
}

pub fn ordinary(random: &mut Source) -> Case {
    let data = picture(random);
    Case::sized(data, side(random))
}

pub fn damaged(random: &mut Source) -> Case {
    let mut data =
        if random.one_in(4) { random.pick(PICTURES).as_bytes().to_vec() } else { picture(random).into_bytes() };
    for _ in 0..=random.below(3) {
        let place = random.below(data.len());
        let end = data.len().min(place + 1 + random.below(24));
        match random.below(6) {
            0 => data[place] = random.below(256) as u8,
            1 => data[place] = b" \"'<>&;/=-.eE%,#0"[random.below(17)],
            2 => drop(data.drain(place..end)),
            3 => {
                let part = data[place..end].to_vec();
                let target = random.below(data.len());
                data.splice(target..target, part);
            }
            _ => drop(data.splice(place..place, one(random, TOKENS).bytes())),
        }
        if data.is_empty() {
            break;
        }
    }
    let side = side(random).min(128.0);
    let mut case = Case::sized(data, side);
    if random.one_in(10) {
        case.scale = [0.0, -1.0, 1e9, f64::NAN, 1e-9, 200.0][random.below(6)];
    }
    case
}

fn limited(random: &mut Source) -> Case {
    let limits = Limits { work: 1 << (8 + random.below(10)), bytes: 1 << (12 + random.below(8)) };
    Case { limits: Some(limits), ..ordinary(random) }
}

fn pictures() -> Vec<Case> {
    let sides = [1.0, 16.0, 64.0, 100.5, 512.0];
    PICTURES.iter().flat_map(|picture| sides.map(|side| Case::sized(*picture, side))).collect()
}

fn framed(body: &str, side: f64) -> Case {
    Case::sized(format!("<svg viewBox=\"0 0 100 100\">{body}</svg>"), side)
}

fn sizes() -> Vec<Case> {
    let sized = |width: &str, height: &str, scale: f64| {
        let data = format!("<svg width='{width}' height='{height}'><path d='M0 0L9 9H0'/></svg>");
        Case { limits: None, scale, data: data.into() }
    };
    let mut cases = Vec::new();
    for scale in [0.0, -1.0, 1.0, 0.99, 1e-300, 1e300, f64::INFINITY, f64::NAN] {
        cases.extend([sized("1", "1", scale), sized("0.3", "7", scale), sized("1e30", "1e-30", scale)]);
    }
    for (width, height) in [("16384", "1"), ("1", "16385"), ("4096", "4096"), ("4097", "4096"), ("16384", "1024.1")] {
        cases.extend([sized(width, height, 1.0), sized(width, height, 1.000_01)]);
    }
    cases
}

fn nested(count: usize, open: &str, body: &str, close: &str) -> String {
    format!("{}{body}{}", open.repeat(count), close.repeat(count))
}

fn chain(count: usize, link: impl Fn(usize) -> String) -> String {
    (0..count).map(link).collect()
}

fn extreme() -> Vec<Case> {
    let mut bodies = Vec::new();
    for count in 60..=67 {
        let used = |index: usize| format!("<g id='g{}'><use href='#g{index}' opacity='.99'/></g>", index + 1);
        let ramp = |index: usize| format!("<linearGradient id='c{}' href='#c{index}'/>", index + 1);
        let clip = |index: usize| {
            format!(
                "<clipPath id='k{}' clip-path='url(#k{index})'><circle cx='50' cy='50' r='{}'/></clipPath>",
                index + 1,
                60 - index / 2
            )
        };
        bodies.extend([
            nested(count, "<g opacity='.99'>", "<circle r='70' fill='teal'/>", "</g>"),
            nested(count, "<svg x='.5' clip-path='circle(80)'>", "<circle r='70' fill='teal'/>", "</svg>"),
            format!("<g id='g0'><rect width='70' height='50'/></g>{}<use href='#g{count}' x='9'/>", chain(count, used)),
            format!(
                "<linearGradient id='c0'><stop stop-color='red'/><stop offset='1'/></linearGradient>{}\
                <rect width='90' height='90' fill='url(#c{count}) tan'/>",
                chain(count, ramp),
            ),
            format!(
                "<clipPath id='k0'><rect width='60' height='70'/></clipPath>{}\
                <rect width='99' height='99' clip-path='url(#k{count})'/>",
                chain(count, clip),
            ),
        ]);
    }
    bodies.extend([
        "<g id='a'><circle r='30'/><use href='#a' x='20'/></g>".into(),
        "<g id='a'><circle r='30'/><use href='#b' x='20'/></g><g id='b'><use href='#a' y='20'/></g>".into(),
        "<clipPath id='a' clip-path='url(#a)'><circle r='30'/></clipPath><rect width='90' height='90' clip-path='url(#a)'/>".into(),
        "<clipPath id='a'><circle r='30' clip-path='url(#a)'/></clipPath><rect width='90' height='90' clip-path='url(#a)'/>".into(),
        "<linearGradient id='a' href='#b'/><radialGradient id='b' href='#a'/><rect width='90' height='90' fill='url(#a) red'/>".into(),
    ]);
    let doubled =
        |index: usize| format!("<g id='g{0}'><use href='#g{index}'/><use href='#g{index}' x='1'/></g>", index + 1);
    for count in [8, 12, 16, 20, 40] {
        bodies.push(format!(
            "<rect id='g0' width='9' height='9' opacity='.7'/>{}<use href='#g{count}'/>",
            chain(count, doubled)
        ));
    }
    let line = |looks: &str| format!("<path d='M0 50h100L50 0 9 90 z' fill='none' stroke='red' {looks}/>");
    for width in ["0", "1e-9", "1e4", "1e9", "1e38", "3e38", "-2", "4e38"] {
        for join in ["miter", "bevel"] {
            bodies.push(line(&format!("stroke-width='{width}' stroke-linejoin='{join}' stroke-linecap='square'")));
        }
    }
    for dashes in ["0", "0 0", "1e-9", "1e-4 2", "0 5", "5 0", "1e30", "3e38 3e38", ".001", ".0001 0 0", "-1 2", "nan"]
    {
        for offset in ["0", "7", "-7", "1e9", "-1e30", "3e38"] {
            bodies.push(line(&format!("stroke-width='3' stroke-dasharray='{dashes}' stroke-dashoffset='{offset}'")));
        }
    }
    for number in ["1e5", "1e9", "1e20", "3e38", "1e39", "-1e30", "1e-30", "1e-45"] {
        bodies.extend([
            format!("<path d='M0 0L{number} 50L50 {number}Q9 9 {number} 0C{number} 7 9 9 1 1T{number} 5 40 40z'/>"),
            format!("<rect x='-{number}' y='9' width='{number}' height='50' rx='{number}'/>"),
            format!("<ellipse cx='50' cy='50' rx='{number}' ry='20' stroke='red' stroke-width='5'/>"),
            format!("<rect width='50' height='50' transform='scale({number})' stroke='red'/>"),
            format!("<rect width='50' height='50' transform='translate({number} 5)' clip-path='inset({number})'/>"),
            format!("<linearGradient id='a' x2='{number}'><stop stop-color='red'/><stop offset='1'/></linearGradient><rect width='90' height='90' fill='url(#a)'/>"),
            format!("<radialGradient id='a' r='{number}' fx='{number}'><stop stop-color='red'/><stop offset='1'/></radialGradient><rect width='90' height='90' fill='url(#a)'/>"),
        ]);
    }
    bodies.push(line("stroke-width='3' stroke-linecap='square' stroke-dasharray='4 3' stroke-dashoffset='4'"));
    for rule in ["evenodd", "nonzero"] {
        let star = format!("polygon({rule}, 50% 0%, 80% 100%, 0% 40%, 100% 40%, 20% 100%)");
        bodies.push(format!("<rect width='90' height='90' clip-path='{star}'/>"));
    }
    for spread in ["pad", "repeat"] {
        bodies.push(format!(
            "<radialGradient id='a' r='.3' fr='.3' spreadMethod='{spread}'><stop stop-color='red'/><stop offset='1'/></radialGradient>\
            <rect width='90' height='90' fill='url(#a)'/>"
        ));
    }
    for (focus, spread) in
        [(".9", "pad"), ("1.7", "pad"), (".8", "repeat"), ("-1", "repeat"), (".8", "reflect"), ("2", "reflect")]
    {
        bodies.push(format!(
            "<radialGradient id='a' cx='.5' r='.3' fx='{focus}' fr='.1' spreadMethod='{spread}'><stop stop-color='red'/>\
            <stop offset='.7' stop-color='tan'/><stop offset='1'/></radialGradient><rect width='90' height='90' fill='url(#a)'/>"
        ));
    }
    for stops in [1, 2, 63, 64, 65, 1000, 5000] {
        let stops = chain(stops, |index| {
            format!("<stop offset='.{index:04}' stop-color='#{:06x}'/>", index * 7919 % (1 << 24))
        });
        for spread in ["pad", "repeat", "reflect"] {
            bodies.push(format!(
                "<radialGradient id='a' r='.3' spreadMethod='{spread}'>{stops}</radialGradient><rect width='90' height='90' fill='url(#a)'/>"
            ));
        }
    }
    let limits = Some(Limits { work: 1 << 20, bytes: 1 << 24 });
    let mut cases: Vec<Case> = bodies.iter().map(|body| Case { limits, ..framed(body, 48.0) }).collect();
    cases.push(Case::sized(
        "<svg viewBox='0 0 64 64'><linearGradient id='a' gradientUnits='userSpaceOnUse' x2='64'><stop offset='.5078125' stop-color='red'/>\
        <stop offset='.5078125' stop-color='blue'/></linearGradient><rect width='64' height='64' fill='url(#a)'/></svg>",
        64.0,
    ));
    cases.extend([1_398_099, 1_398_100].map(|count| {
        let box_clip = "<clipPath id='a' clipPathUnits='objectBoundingBox'><circle r='.7'/></clipPath>";
        let path = format!("<path fill='none' d='M0 0V90H90{}'/>", "h1".repeat(count));
        framed(&format!("{box_clip}<g clip-path='url(#a)'>{path}<circle r='50'/></g>"), 16.0)
    }));
    cases
}

fn with_many_effects() -> Vec<Case> {
    let line = |index: usize, looks: &str| {
        let color = index * 0x23_57_11 % (1 << 24);
        format!(
            "<path d='M{index} 1L99 {}L9 99' fill='none' stroke='#{color:06x}' stroke-width='3'{looks}/>",
            99 - index
        )
    };
    let blend = |index: usize| ["multiply", "hue", "color-dodge", "screen"][index % 4];
    let blended = |index: usize| line(index, &format!(" style='mix-blend-mode:{}'", blend(index)));
    let isolated = |index: usize| {
        nested(4, "<g style='isolation:isolate' opacity='.9'>", &(blended(index) + &line(index + 40, "")), "</g>")
    };
    let cut = |index: usize| line(index, " clip-path='circle(40%)'");
    let linked =
        |index: usize| format!("<rect x='{index}' width='9' height='9' fill='url(#{}) red'/>", "a".repeat(200));
    let bodies = [chain(24, blended), chain(8, isolated), chain(24, cut), chain(24, linked)];
    let mut cases = Vec::new();
    for body in bodies {
        for work in std::iter::successors(Some(1500), |work| Some(work * 21 / 20)).take(90) {
            cases.push(Case { limits: Some(Limits { work, bytes: 1 << 28 }), ..framed(&body, 90.0) });
        }
        for sheets in 0..10 {
            cases.push(Case { limits: Some(Limits { work: 1 << 20, bytes: sheets * 90 * 90 }), ..framed(&body, 90.0) });
        }
    }
    cases
}

fn with_many_layers() -> Vec<Case> {
    let wide = |body: String| Case {
        limits: None,
        scale: 1.0,
        data: format!("<svg width='16384' height='128'>{body}</svg>").into(),
    };
    let plain = "<g opacity='.9'><rect width='90' height='60' fill='#9cf'/>";
    let alone = "<g style='isolation:isolate'><rect width='90' height='60' fill='#9cf'/>";
    let mixed = "<g style='isolation:isolate'><circle r='70' fill='#f96' style='mix-blend-mode:multiply'/></g>";
    let plain = (14..=18).map(|count| wide(nested(count, plain, "<circle r='70'/>", "</g>")));
    plain.chain((28..=33).map(|count| wide(nested(count, alone, mixed, "</g>")))).collect()
}

fn budgets() -> Vec<Case> {
    let mut cases = Vec::new();
    for picture in &PICTURES[..5] {
        for work in std::iter::successors(Some(64), |work| Some(work * 23 / 20)).take(60) {
            cases.push(Case { limits: Some(Limits { work, bytes: 1 << 28 }), ..Case::sized(*picture, 64.0) });
        }
        for bytes in [0, 1 << 10, 1 << 12, (1 << 14) - 1, 1 << 14, 1 << 15, 1 << 16, 1 << 17] {
            cases.push(Case { limits: Some(Limits { work: 1 << 20, bytes }), ..Case::sized(*picture, 64.0) });
        }
    }
    cases
}
