use super::random::Random;
use std::ops::{Deref, DerefMut};

pub struct Source {
    random: Random,
    has_angles: bool,
}

impl Source {
    pub fn new(seed: u64, has_angles: bool) -> Self {
        Self { random: Random::new(seed), has_angles }
    }
}

impl Deref for Source {
    type Target = Random;

    fn deref(&self) -> &Random {
        &self.random
    }
}

impl DerefMut for Source {
    fn deref_mut(&mut self) -> &mut Random {
        &mut self.random
    }
}

pub const PICTURES: &[&str] = &[
    r##"<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none"><path fill-rule="evenodd" clip-rule="evenodd" d="M12 2C6.480 2 2 6.480 2 12s4.480 10 10 10 10-4.480 10-10S17.520 2 12 2Zm5 7.6-6 6.1c-.4.4-1 .4-1.400 0L7 13.100c-1-1 .4-2.400 1.400-1.400l1.900 1.900 5.300-5.400C16.600 7.200 18 8.600 17 9.600Z" fill="#2A2A2A"/><circle cx="12" cy="12" r="5.5" stroke="#fff" stroke-width="1.33" stroke-linejoin="bevel" stroke-dasharray="3 2"/></svg>"##,
    r##"<svg viewBox="0 0 100 60"><defs><linearGradient id="a" x2="1" gradientTransform="matrix(.9 .4 -.3 .8 0 .1)"><stop offset="5%" stop-color="red"/><stop offset=".9" style="stop-color:hsl(120, 50%, 40%);stop-opacity:.4"/></linearGradient><radialGradient id="b" xlink:href="#a" r="40%" fx=".3" spreadMethod="reflect"/></defs><rect width="100" height="60" fill="url(#b) blue"/><path d="M10 10h40v30z" fill="url(#a)" stroke="url(#b)" stroke-width="6"/></svg>"##,
    r##"<svg width="80" height="80"><clipPath id="p"><circle cx="40" cy="40" r="30"/><rect x="50" width="30" height="20" clip-rule="evenodd"/></clipPath><g clip-path="url(#p)" opacity=".6"><rect width="50" height="80" fill="teal"/><rect x="30" width="50" height="80" fill="orange" opacity=".5"/></g><path d="M5 5L75 75" stroke="navy" stroke-width="4" stroke-linecap="square" clip-path="inset(10% 5px round 4px)"/></svg>"##,
    r##"<svg viewBox="0 0 90 90"><symbol id="s" viewBox="0 0 10 10" preserveAspectRatio="xMinYMax slice"><path d="M0 0 10 5 0 12z"/></symbol><use href="#s" x="5" y="5" width="30" height="40" fill="green"/><use href="#s" x="40" width="40" height="20" fill="red" transform="translate(9 -5) scale(.9 1.1)"/><svg x="40" y="50" width="30" height="30" viewBox="0 0 5 5"><circle r="3" fill="purple"/></svg><switch><g systemLanguage="uk"/><rect y="80" width="9" height="9"/></switch></svg>"##,
    r##"<svg viewBox="0 0 64 64" style="isolation:isolate"><rect width="64" height="64" fill="#c94"/><g style="mix-blend-mode:multiply"><circle cx="24" cy="32" r="20" fill="#4bd"/><circle cx="40" cy="32" r="20" fill="#d4b" style="mix-blend-mode:screen"/></g><path d="M8 8Q32 60 56 8T64 64" fill="none" stroke="#fffc" stroke-width="3" stroke-miterlimit="1" style="mix-blend-mode:color-dodge"/></svg>"##,
    "<svg viewBox='0 0 9 9'/>",
];

pub const ANGLED: &[&str] = &[
    r##"<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none"><path fill-rule="evenodd" clip-rule="evenodd" d="M12 2a10 10 0 1 0 0 20 10 10 0 0 0 0-20Zm5 7.6-6 6.1a1 1 0 0 1-1.400 0l-2.600-2.600a1 1 0 1 1 1.400-1.400l1.900 1.900 5.300-5.400A1 1 0 1 1 17 9.600Z" fill="#2A2A2A"/><circle cx="12" cy="12" r="5.5" stroke="#fff" stroke-width="1.33" stroke-linejoin="round" stroke-dasharray="3 2"/></svg>"##,
    r##"<svg viewBox="0 0 100 60"><defs><linearGradient id="a" x2="1" gradientTransform="rotate(30)"><stop offset="5%" stop-color="red"/><stop offset=".9" style="stop-color:hsl(120, 50%, 40%);stop-opacity:.4"/></linearGradient><radialGradient id="b" xlink:href="#a" r="40%" fx=".3" spreadMethod="reflect"/></defs><rect width="100" height="60" fill="url(#b) blue"/><path d="M10 10h40v30z" fill="url(#a)" stroke="url(#b)" stroke-width="6"/></svg>"##,
    r##"<svg viewBox="0 0 90 90"><symbol id="s" viewBox="0 0 10 10" preserveAspectRatio="xMinYMax slice"><path d="M0 0 10 5 0 12z"/></symbol><use href="#s" x="5" y="5" width="30" height="40" fill="green"/><use href="#s" x="40" width="40" height="20" fill="red" transform="rotate(20 60 20)"/><svg x="40" y="50" width="30" height="30" viewBox="0 0 5 5"><circle r="3" fill="purple"/></svg><switch><g systemLanguage="uk"/><rect y="80" width="9" height="9"/></switch></svg>"##,
    r##"<svg viewBox="0 0 48 48" fill="none" stroke-linecap="round" stroke-linejoin="round"><path d="M6 30 16 8l9 24A9 5 30 0 1 40 38" stroke="#07c" stroke-width="5" stroke-dasharray="14 9"/><rect x="12" y="4" width="20" height="9" transform="skewX(25) skewY(-8)" fill="#e74" stroke="#222"/></svg>"##,
];

pub const TOKENS: &str = "<g>|</g>|<g opacity='.5'>|/>|<|>|'|\"|#|0|-|.|e|1e9|1e30|-1e5|NaN|%|z|M|A|a1 1 0 011 1|,|url(#a)|url(#p)| fill='red'|\
    <use href='#a'/>|<use href='#g'/>|</defs>|<defs>|em|;|<path d='M0 0L50 50'/>|clip-path='url(#p)' |opacity='.3' |0.0000001";

pub fn one(random: &mut Source, words: &'static str) -> &'static str {
    random.pick(&words.split('|').collect::<Vec<_>>())
}

fn number(random: &mut Source) -> String {
    match random.below(24) {
        0 => one(random, "0|-0|1e-3|1e-9|1e4|-1e4|1e9|3e38|1e39|.5|-.5|50.|1e2").into(),
        1..=9 => random.below(100).to_string(),
        10 => (-(random.below(60) as i64)).to_string(),
        11..=17 => format!("{}.{}", random.below(100), random.below(10)),
        _ => format!("{}.{:03}", random.below(120) as i64 - 10, random.below(1000)),
    }
}

fn small(random: &mut Source) -> String {
    match random.below(20) {
        0 => one(random, "0|-3|1e-4|200|1e9|.01").into(),
        1..=9 => random.below(24).to_string(),
        _ => format!("{}.{}", random.below(16), random.below(100)),
    }
}

fn unit(random: &mut Source) -> &'static str {
    if random.one_in(8) { one(random, "px|%|em|pt|mm|ex|x") } else { "" }
}

fn length(random: &mut Source) -> String {
    number(random) + unit(random)
}

fn short(random: &mut Source) -> String {
    small(random) + unit(random)
}

fn share(random: &mut Source) -> String {
    match random.below(12) {
        0 => one(random, "0|1|-1|2|100%|0%|.999|1e-6").into(),
        1..=3 => format!("{}%", random.below(120)),
        _ => format!(".{}", random.below(100)),
    }
}

fn list(random: &mut Source, count: usize, item: fn(&mut Source) -> String) -> String {
    let items: Vec<String> = (0..count).map(|_| item(random)).collect();
    items.join(one(random, " |,| , "))
}

fn color(random: &mut Source) -> String {
    match random.below(6) {
        0 => one(random, "red|lime|blue|black|white|currentColor|teal|orange|transparent|rebeccapurple").into(),
        1 => format!("rgba({},{},{},{})", random.below(256), random.below(256), random.below(256), share(random)),
        2 => format!("#{:08x}", random.next() as u32),
        _ => format!("#{:06x}", random.below(1 << 24)),
    }
}

fn paint(random: &mut Source) -> String {
    match random.below(12) {
        0 => "none".into(),
        1..=3 => format!("url(#{})", one(random, "a|b|c|d")),
        4 => format!("url(#{}) {}", one(random, "a|b|c|d|p|zz"), color(random)),
        _ => color(random),
    }
}

fn transform(random: &mut Source) -> String {
    let mut steps = Vec::new();
    for _ in 0..1 + random.below(3) {
        let kind = if random.has_angles { random.below(8) } else { random.below(5) };
        steps.push(match kind {
            0 | 1 => format!("translate({} {})", small(random), small(random)),
            2 => format!("scale({})", one(random, ".5|1.5|-1|2 .7|0|.01|1 -1|30")),
            3 => format!("scale({}.{} {}.{})", random.below(3), random.below(100), random.below(3), random.below(100)),
            5 => format!("rotate({} {})", random.below(360), list(random, 2, number)),
            6 => format!("skewX({})", random.below(80)),
            7 => format!("skewY({})", random.below(80)),
            _ => format!(
                "matrix(1.{0} .{1} -.{0} .{2} {3} 5)",
                random.below(9),
                random.below(99),
                random.below(99),
                random.below(30)
            ),
        });
    }
    steps.join(" ")
}

const BLENDS: &str = "normal|multiply|screen|overlay|darken|lighten|color-dodge|color-burn|hard-light|soft-light|difference|\
    exclusion|hue|saturation|color|luminosity";

fn clip(random: &mut Source) -> String {
    match random.below(12) {
        0 => format!("circle({} at {})", short(random), list(random, 2, length)),
        1 => one(random, "circle()|circle(farthest-side at left 20%)|ellipse()|ellipse(closest-side farthest-side at top right)|none|circle(40%)|\
            polygon(evenodd, 0 0, 100% 0, 50% 100%, 10% 10%, 90% 90%)|inset(5%)|inset(1 2 3 4 round 6)|inset(60%)|circle(-1px)|path('M0 0')").into(),
        2 => format!("ellipse({} at {} bottom)", list(random, 2, short), length(random)),
        3 => {
            let count = 1 + random.below(5);
            format!("inset({} round {})", list(random, count, short).replace(',', " "), short(random))
        }
        4 => {
            let count = 2 * (2 + random.below(5)) + usize::from(random.one_in(9));
            format!("polygon({})", list(random, count, length))
        }
        _ => format!("url(#{})", one(random, "p|q|r|p|q|a|zz")),
    }
}

fn look(random: &mut Source, is_group: bool) -> Vec<(&'static str, String)> {
    let mut looks: Vec<(&str, String)> = Vec::new();
    let count = if is_group { random.below(4) } else { 1 + random.below(6) };
    for _ in 0..count {
        let (name, value) = match random.below(40) {
            0..=6 => ("fill", paint(random)),
            7..=11 => ("stroke", paint(random)),
            12..=14 => ("stroke-width", short(random)),
            15 => ("fill-opacity", share(random)),
            16 => ("stroke-opacity", share(random)),
            17..=19 => ("opacity", share(random)),
            20 => (
                "stroke-linecap",
                one(random, if random.has_angles { "butt|round|square" } else { "butt|square" }).into(),
            ),
            21 => (
                "stroke-linejoin",
                one(random, if random.has_angles { "miter|round|bevel" } else { "miter|bevel" }).into(),
            ),
            22 => ("stroke-miterlimit", one(random, "1|1.5|2|10|100").into()),
            23 | 24 => {
                let count = 1 + random.below(4);
                ("stroke-dasharray", list(random, count, short))
            }
            25 => ("stroke-dashoffset", number(random)),
            26 => ("fill-rule", one(random, "evenodd|nonzero").into()),
            27 => ("clip-rule", one(random, "evenodd|nonzero").into()),
            28..=30 => ("transform", transform(random)),
            31..=33 => ("clip-path", clip(random)),
            34 => ("mix-blend-mode", one(random, BLENDS).into()),
            35 => ("isolation", one(random, "isolate|auto").into()),
            36 => ("paint-order", one(random, "stroke|normal|markers stroke").into()),
            37 => ("color", color(random)),
            38 => ("font-size", short(random)),
            _ if random.one_in(3) => ("visibility", one(random, "hidden|visible").into()),
            _ if random.one_in(3) => ("display", one(random, "none|inline").into()),
            _ => ("overflow", one(random, "visible|hidden").into()),
        };
        if looks.iter().all(|(known, _)| *known != name) {
            looks.push((name, value));
        }
    }
    looks
}

fn attributes(random: &mut Source, looks: Vec<(&'static str, String)>) -> String {
    let is_style = random.one_in(3);
    let (mut result, mut style) = (String::new(), String::new());
    for (name, value) in looks {
        if name.starts_with("mix") || name.starts_with("iso") || is_style && name != "transform" {
            style += &format!("{name}:{value};");
        } else {
            result += &format!(" {name}=\"{value}\"");
        }
    }
    if !style.is_empty() {
        result += &format!(" style=\"{style}\"");
    }
    if random.one_in(6) {
        result += &format!(" class=\"{}\"", one(random, "k|l|k l"));
    }
    result
}

fn path(random: &mut Source) -> String {
    let commands = if random.has_angles {
        "L|l|H|h|V|v|C|c|S|s|Q|q|T|t|A|a|Z|z|M|m|C|L|A"
    } else {
        "L|l|H|h|V|v|C|c|S|s|Q|q|T|t|Z|z|M|m|C|L"
    };
    let count = 1 + random.below(7);
    let mut data = format!("M{}", list(random, 2, number));
    for _ in 0..count {
        let command = one(random, commands);
        data += command;
        let is_relative = command.as_bytes()[0] >= b'a';
        let item = if is_relative && !random.one_in(6) { small } else { number };
        data += &match command.to_ascii_lowercase().as_str() {
            "z" => String::new(),
            "h" | "v" => item(random),
            "a" => {
                let flags = one(random, "0 0 |1,0,|01|10|1 1 |00|11");
                format!("{} {} {}{}", list(random, 2, small), random.below(180), flags, list(random, 2, item))
            }
            command => {
                let count = match command {
                    "c" => 6,
                    "s" | "q" => 4,
                    _ => 2,
                };
                let times = 1 + usize::from(random.one_in(5));
                list(random, count * times, item)
            }
        };
    }
    data
}

fn shape(random: &mut Source) -> String {
    let geometry = match random.below(12) {
        0..=4 => format!("path d=\"{}\"", path(random)),
        5 | 6 => {
            let mut result = format!("rect width=\"{}\" height=\"{}\"", length(random), length(random));
            if !random.one_in(3) {
                result += &format!(" x=\"{}\" y=\"{}\"", length(random), length(random));
            }
            if random.one_in(3) {
                result += &format!(" {}=\"{}\"", one(random, "rx|ry"), short(random));
            }
            result
        }
        7 => format!("circle cx=\"{}\" cy=\"{}\" r=\"{}\"", length(random), length(random), short(random)),
        8 => {
            let radii = one(random, "rx ry|rx|ry|rx ry");
            let radii: Vec<String> = radii.split(' ').map(|name| format!("{name}=\"{}\"", short(random))).collect();
            format!("ellipse cx=\"{}\" cy=\"{}\" {}", length(random), length(random), radii.join(" "))
        }
        9 => {
            let ends: Vec<String> =
                ["x1", "y1", "x2", "y2"].iter().map(|name| format!("{name}=\"{}\"", length(random))).collect();
            format!("line {} stroke=\"{}\"", ends.join(" "), color(random))
        }
        _ => {
            let count = 2 * (1 + random.below(6)) + usize::from(random.one_in(9));
            format!("{} points=\"{}\"", one(random, "polyline|polygon"), list(random, count, number))
        }
    };
    let mut looks = look(random, false);
    if geometry.starts_with("line") {
        looks.retain(|(name, _)| *name != "stroke");
    }
    let id = if random.one_in(6) { format!(" id=\"{}\"", one(random, "f|g|h")) } else { String::new() };
    format!("<{geometry}{id}{}/>", attributes(random, looks))
}

fn place(random: &mut Source) -> String {
    let mut result = String::new();
    for name in ["x", "y", "width", "height"] {
        if random.one_in(2) {
            result += &format!(" {name}=\"{}\"", length(random));
        }
    }
    result
}

fn frame(random: &mut Source) -> String {
    let aspect = one(
        random,
        "|||| preserveAspectRatio=\"none\"| preserveAspectRatio=\"xMaxYMin slice\"| preserveAspectRatio=\"xMinYMax\"",
    );
    match random.below(3) {
        0 => String::new(),
        1 => format!(" viewBox=\"0 0 {} {}\"{aspect}", 1 + random.below(100), 1 + random.below(100)),
        _ => format!(
            " viewBox=\"{} {} {} {}\"{aspect}",
            small(random),
            small(random),
            1 + random.below(100),
            1 + random.below(100)
        ),
    }
}

fn element(random: &mut Source, depth: usize, result: &mut String) {
    let kind = if depth > 4 { 0 } else { random.below(20) };
    let name = match kind {
        0..=11 => return result.push_str(&shape(random)),
        12 | 13 => {
            let looks = look(random, true);
            let link = one(random, "f|g|h|s|t|f|g|a|zz");
            let place = if random.one_in(2) { place(random) } else { String::new() };
            return result.push_str(&format!("<use href=\"#{link}\"{place}{}/>", attributes(random, looks)));
        }
        14 => "svg",
        15 => "switch",
        16 => "a",
        _ => "g",
    };
    let looks = look(random, true);
    result.push_str(&format!("<{name}{}", attributes(random, looks)));
    if name == "svg" {
        result.push_str(&place(random));
        result.push_str(&frame(random));
    }
    if random.one_in(6) {
        result.push_str(&format!(" id=\"{}\"", one(random, "f|g|h")));
    }
    result.push('>');
    for _ in 0..random.below(5) {
        element(random, depth + 1, result);
    }
    result.push_str(&format!("</{name}>"));
}

fn gradient(random: &mut Source, id: &str) -> String {
    let is_linear = random.one_in(2);
    let name = if is_linear { "linearGradient" } else { "radialGradient" };
    let mut result = format!("<{name} id=\"{id}\"");
    let is_box = !random.one_in(3);
    if !is_box {
        result += " gradientUnits=\"userSpaceOnUse\"";
    }
    let names = if is_linear { "x1|x2|y1|y2" } else { "cx|cy|r|fx|fy|fr" };
    for name in names.split('|').filter(|_| random.one_in(2)).collect::<Vec<_>>() {
        let value = if is_box { share(random) } else { length(random) };
        result += &format!(" {name}=\"{value}\"");
    }
    if random.one_in(3) {
        let turn = if random.has_angles { "rotate(20) scale(.7)" } else { "matrix(.7 .2 -.3 .8 .1 0)" };
        result += &format!(" gradientTransform=\"{}\"", if is_box { turn.into() } else { transform(random) });
    }
    if random.one_in(3) {
        result += &format!(" spreadMethod=\"{}\"", one(random, "reflect|repeat|pad"));
    }
    if random.one_in(3) {
        result += &format!(" xlink:href=\"#{}\"", one(random, "a|b|c|d|f"));
    }
    result += ">";
    let count = if random.one_in(4) { 0 } else { 1 + random.below(5) };
    let mut offset = 0;
    for _ in 0..count {
        offset += random.below(60);
        let opacity = if random.one_in(3) { format!(" stop-opacity=\"{}\"", share(random)) } else { String::new() };
        result += &format!("<stop offset=\"{offset}%\" stop-color=\"{}\"{opacity}/>", color(random));
        if random.one_in(5) {
            offset = offset.saturating_sub(20);
        }
    }
    result + &format!("</{name}>")
}

fn clip_path(random: &mut Source, id: &str) -> String {
    let mut result = format!("<clipPath id=\"{id}\"");
    let is_box = random.one_in(3);
    if is_box {
        result += " clipPathUnits=\"objectBoundingBox\"";
    }
    if random.one_in(5) {
        result += &format!(" clip-path=\"url(#{})\"", one(random, "p|q|r"));
    }
    if random.one_in(5) {
        result += &format!(" transform=\"{}\"", transform(random));
    }
    result += ">";
    for _ in 0..1 + random.below(3) {
        if is_box && !random.one_in(4) {
            result += one(
                random,
                "<circle cx='.5' cy='.5' r='.5'/>|<rect width='.7' height='1' rx='.1'/>|<path d='M0 0L1 .2L.4 1z'/>|\
                <path d='M0 0h1v1h-1zM.2 .2h.6v.6h-.6z' clip-rule='evenodd'/>|<ellipse cx='.5' cy='.5' rx='.6' ry='.3'/>",
            );
        } else if random.one_in(6) {
            result += "<use href=\"#f\"/>";
        } else {
            result += &shape(random);
        }
    }
    result + "</clipPath>"
}

pub fn picture(random: &mut Source) -> String {
    let mut result = String::from("<svg");
    match random.below(8) {
        0 => result += &format!(" width=\"{}\" height=\"{}\"", 1 + random.below(200), 1 + random.below(200)),
        1 => result += &format!(" width=\"{}\" viewBox=\"0 0 100 {}\"", 1 + random.below(200), 20 + random.below(100)),
        2 => {
            result += &format!(
                " width=\"100\" height=\"{}\" viewBox=\"{} {} 100 {}\" preserveAspectRatio=\"{}\"",
                20 + random.below(100),
                small(random),
                small(random),
                20 + random.below(100),
                one(random, "none|xMidYMid slice|xMinYMax|xMaxYMin meet"),
            );
        }
        _ => result += &format!(" viewBox=\"0 0 100 {}\"", 50 + random.below(80)),
    }
    let looks = if random.one_in(3) { look(random, true) } else { Vec::new() };
    result += &attributes(random, looks);
    result += ">";
    if random.one_in(5) {
        let (first, second) = (look(random, true), look(random, false));
        for (selector, looks) in [(".k", first), (one(random, "path|rect.l|g|.l"), second)] {
            let body: Vec<String> = looks.iter().map(|(name, value)| format!("{name}:{value}")).collect();
            result += &format!("<style>{selector}{{{}}}</style>", body.join(";"));
        }
    }
    result += "<defs>";
    for id in ["a", "b", "c", "d"] {
        if random.one_in(2) {
            result += &gradient(random, id);
        }
    }
    for id in ["p", "q", "r"] {
        if random.one_in(2) {
            result += &clip_path(random, id);
        }
    }
    for id in ["s", "t"] {
        if random.one_in(3) {
            result += &format!("<symbol id=\"{id}\"{}>{}</symbol>", frame(random), shape(random));
        }
    }
    result += "</defs>";
    for _ in 0..1 + random.below(6) {
        element(random, 0, &mut result);
    }
    result + "</svg>"
}
