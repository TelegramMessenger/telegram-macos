use super::random::Random;

pub const DOCUMENTS: &[&str] = &[
    r##"<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24" fill="none"><path fill-rule="evenodd" clip-rule="evenodd" d="M4 4h16v16H4z" fill="#2A2A2A"/><circle cx="12" cy="12" r="5.5" stroke="#fff" stroke-width="1.33" stroke-linejoin="round"/></svg>"##,
    r##"<?xml version="1.0"?><svg viewBox="0 0 90 60" preserveAspectRatio="xMinYMax slice"><defs><linearGradient id="a" x2="1" gradientUnits="userSpaceOnUse" gradientTransform="rotate(30)"><stop offset="5%" stop-color="red"/><stop offset=".9" style="stop-color:hsl(120, 50%, 40%);stop-opacity:.4"/></linearGradient><radialGradient id="b" xlink:href="#a" r="60%" fx=".2"/></defs><rect width="90" height="60" fill="url(#b) blue"/></svg>"##,
    r##"<svg viewBox="0 0 9 9"><style>/* one */ rect{fill:red;stroke:blue!important} .a,.b.c{fill:#0f0;opacity:.5} #d{fill:rgb(10% 20% 30% / 40%)} g > rect{fill:none} * {stroke-width:3} rect.a#d{color:tan}</style><rect class="a" stroke="green"/><rect class="b  c" id="d" style="fill:orange!important;/* x:y; */stroke:pink"/><g class="b c a"><rect fill="inherit"/></g></svg>"##,
    r##"<svg:svg xmlns:svg="http://www.w3.org/2000/svg" viewBox="0 0 5 5"><svg:g><g/><svg:path d="M0 0"/><x:path/><svg:a:b/></svg:g></svg:svg>"##,
    r##"<svg width="100" height="50"><style type="text/css"><![CDATA[@media print{.a{fill:red}} .a{fill:lime} @import "x";path.a{mix-blend-mode:multiply}]]></style><path class="a" d="M1 1L5 5" style="mix-blend-mode: screen; isolation: isolate"/><image href="data:image/png;base64,AAAA" width="4" height="4" image-rendering="pixelated"/><image xlink:href="#a" id="i"/></svg>"##,
    r##"<svg viewBox="0 0 200 100" font-family="Arial, sans-serif" font-size="12"><text x="10" y="20" text-anchor="middle" style="font: italic bold 2em/1.2 'Courier New', monospace">A &amp; B<tspan dy="1.2em" baseline-shift="super" fill="context-fill">c<style>d</style></tspan> <![CDATA[<e>]]></text><text font="12px serif" font-size="smaller" letter-spacing=".1em">f</text></svg>"##,
    r##"<!DOCTYPE svg [<!ENTITY a "b">]><svg width="4cm" height="3in"><g id="a&amp;b" systemLanguage="uk"><use href="#a&#38;b" xlink:href="#c"/></g><switch><foreignObject/><path id="c" fill="&quot;url(#c)&quot;"/></switch><use xlink:href="#a&amp;b" width="5"/><path clip-path="url( '#c' )" mask="URL(&quot;#a&amp;b&quot;)" filter="blur(2px) url(#c)" marker="url(#c)" style="marker:url(#c);marker-mid:none;clip-path:circle(5px at 1px)"/></svg>"##,
    r##"<svg width="0" height="10" viewBox="0 0 20 40"><filter id="f" filterUnits="userSpaceOnUse" color-interpolation-filters="sRGB"><feGaussianBlur in="SourceAlpha" stdDeviation="2 1" result="x"/><feOffset dx="1" dy="2"/><feFlood flood-color="currentColor" flood-opacity="50%"/><feComposite operator="arithmetic" k1="1" k2="2" in2="x"/><feColorMatrix type="matrix" values="1 0 0"/><feComponentTransfer><feFuncA type="table" tableValues="0 1"/></feComponentTransfer><feMerge><feMergeNode/></feMerge></filter><mask id="m" mask-type="alpha" maskContentUnits="objectBoundingBox"/><g filter="url(#f)" mask="url(#m)" display="none" visibility="hidden" color="navy"/></svg>"##,
    r##"<svg viewBox="0 0 8 8" stroke-dasharray="1 2 3" stroke-dashoffset="10%"><g stroke-dasharray="1,2" paint-order="stroke" stroke-linecap="square" stroke-linejoin="bevel" stroke-miterlimit="8"><path stroke-dasharray="none" transform="translate(1) skewX(5) scale(2,3)"/><path stroke-dasharray="0 0"/><path stroke-dasharray="1 -1"/></g></svg>"##,
    "<svg/>",
    "<svg width='5'/>",
    "<svg width='5' height='5'></svg>",
    "<g/>",
    "<svg",
    "",
];

pub const ELEMENTS: &str = "svg|g|g|g|path|path|rect|circle|ellipse|line|polyline|polygon|image|use|a|switch|text|text|tspan|tspan|\
    symbol|style|defs|clipPath|mask|marker|pattern|filter|foreignObject|linearGradient|radialGradient|stop|stop|\
    feGaussianBlur|feOffset|feFlood|feMerge|feMergeNode|feTile|feBlend|feComposite|feMorphology|feColorMatrix|\
    feComponentTransfer|feFuncR|feFuncG|feFuncB|feFuncA|feDropShadow|feTurbulence|feImage|feDisplacementMap|\
    feConvolveMatrix|feDiffuseLighting|feSpecularLighting|x:g|Path|title|é";

const PLAIN: &str = "viewBox|preserveAspectRatio|width|height|x|y|d|points|r|rx|ry|cx|cy|x1|y1|x2|y2|fx|fy|fr|dx|dy|rotate|\
    textLength|lengthAdjust|offset|gradientUnits|gradientTransform|spreadMethod|patternUnits|\
    patternContentUnits|patternTransform|clipPathUnits|maskUnits|maskContentUnits|markerUnits|markerWidth|\
    markerHeight|refX|refY|orient|filterUnits|primitiveUnits|in|in2|result|mode|operator|type|values|radius|\
    stdDeviation|tableValues|slope|intercept|amplitude|exponent|k1|k2|k3|k4|requiredExtensions|systemLanguage|\
    data-x|xmlns|Fill|é";

const LOOKS: &[(&str, Values)] = &[
    ("color", Values::Paint),
    ("fill", Values::Paint),
    ("fill", Values::Paint),
    ("fill", Values::Paint),
    ("stroke", Values::Paint),
    ("stroke", Values::Paint),
    ("fill-opacity", Values::Fraction),
    ("stroke-opacity", Values::Fraction),
    ("stroke-width", Values::Length),
    ("stroke-miterlimit", Values::Length),
    ("stroke-linecap", Values::Words("butt|round|square|ROUND|rounded")),
    ("stroke-linejoin", Values::Words("miter|round|bevel|Bevel|arcs")),
    ("stroke-dashoffset", Values::Length),
    ("stroke-dasharray", Values::Lengths),
    ("stroke-dasharray", Values::Lengths),
    ("fill-rule", Values::Words("nonzero|evenodd|EvenOdd|odd")),
    ("clip-rule", Values::Words("nonzero|evenodd|nonZero|odd")),
    ("visibility", Values::Words("visible|hidden|collapse|none")),
    ("paint-order", Values::Words("normal|stroke|fill stroke|markers stroke|markers fill|stroke x|markers")),
    ("opacity", Values::Fraction),
    ("display", Values::Words("none|inline|NONE|block")),
    ("overflow", Values::Words("visible|hidden|auto|scroll")),
    ("clip-path", Values::Link),
    ("clip-path", Values::Words("circle(5px)|inset(1px 2px) url(#a)|polygon(1 2|none")),
    ("mask", Values::Link),
    ("filter", Values::Link),
    ("filter", Values::Words("blur(2px)|none|None|drop-shadow(1px 2px red) url(#a)")),
    (
        "mix-blend-mode",
        Values::Words(
            "normal|multiply|screen|overlay|darken|Lighten|color-dodge|color-burn|hard-light|soft-light|\
            difference|exclusion|hue|saturation|color|luminosity|dar\u{212A}en|plus|color-burn\u{FFFD}|\
            color-dodge and more",
        ),
    ),
    ("isolation", Values::Words("isolate|auto")),
    ("flood-color", Values::Paint),
    ("flood-opacity", Values::Fraction),
    ("color-interpolation-filters", Values::Words("sRGB|linearRGB|auto|rgb")),
    ("image-rendering", Values::Words("pixelated|crisp-edges|optimizeSpeed|auto")),
    ("mask-type", Values::Words("alpha|luminance")),
    ("transform", Values::Transform),
    ("transform", Values::Transform),
    ("stop-color", Values::Paint),
    ("stop-opacity", Values::Fraction),
    ("font", Values::Font),
    ("font", Values::Font),
    ("font-size", Values::Length),
    (
        "font-size",
        Values::Words(
            "medium|small|Large|x-small|x-large|xx-small|xx-large|xxx-large|smaller|LARGER|huge|2REM|1.5rem|\
            1e39rem",
        ),
    ),
    (
        "font-family",
        Values::Words("Arial|serif|'Courier New',serif|x, Times|DejaVu Sans Mono|Fira Code|code||,,georgia"),
    ),
    ("font-weight", Values::Words("bold|Bolder|600|599.99|700x|normal|1e3")),
    ("font-style", Values::Words("italic|oblique 5deg|Italic|normal")),
    ("text-anchor", Values::Words("start|middle|End|x")),
    ("letter-spacing", Values::Length),
    ("word-spacing", Values::Length),
    ("dominant-baseline", Values::Baseline),
    ("alignment-baseline", Values::Baseline),
    ("baseline-shift", Values::Words("super|sub|30%|-.2em|baseline")),
    ("xml:space", Values::Words("preserve|default|Preserve")),
    ("white-space", Values::Words("pre|pre-line|pre-wrap|break-spaces|normal|PRE|Pre-Line")),
    ("direction", Values::Words("rtl|ltr|RTL")),
    ("writing-mode", Values::Words("vertical-rl|tb|tb-rl|horizontal-tb|lr")),
    ("marker", Values::Link),
    ("marker-start", Values::Link),
    ("marker-mid", Values::Link),
    ("marker-end", Values::Link),
    ("color-interpolation-filters-and-more", Values::Paint),
];

#[derive(Clone, Copy)]
enum Values {
    Paint,
    Fraction,
    Length,
    Lengths,
    Link,
    Transform,
    Font,
    Baseline,
    Words(&'static str),
}

const NUMBERS: &str = "0|1|2.5|-3|+4|.5|-.25|10|1e2|1e-3|1e400|-1e400|0e999|99999999999999999999|1.|.|-|1.5.5|7e|3E+2|\
    0.1234567890123456789|1e 2|255|128|360|-0";
const UNITS: &str = "|||px|pt|pc|mm|cm|in|%|%|em|ex|rem|e|x| ";
const PAINTS: &str = "none|None|currentColor|currentcolor |context-fill|context-stroke|transparent|inherit|INHERIT||red|Blue|LIME|\
    black|blac\u{212A}|darkkhaki|lightgoldenrodyellow|rebeccapurple|re\u{301}d|reds|#fff|#1234|#A0b1C2|\
    #a0b1c2d3|#12|#12345|#ggg|#|#12\u{FF13}|#é1|rgb(1,2,3)|rgba(100%, 50%, 0%, .5)|RGB(300 -5 1e2 / 40%)|\
    rgb(1,2)|rgb(1,2,3,4,5)|rgb (9,8,7)|rgb|rgb1,2,3|hsl(120,100%,50%)|hsla(-30 40% 60% / 2)|hsl(1e400,50%,50%)|\
    hsl(725.5,150%,20%)|hsl(1,2,3,4,5)|hsl(200 30 101)|url(#a)|url(#b) red|url('#c')none|\
    URL( \"#a b\" ) context-stroke|url(#z)|url(a)|url(#a|url()|url(#a)url(#b)|\
    rgb(1,2,3                                                              )|red blue|red(|0xff";
const LINKS: &str = "url(#a)|url(#b)|url(#c)|url(#d)|url( '#a' )|url(\"#b\")|url(#a b)|url(# a)|url(#a'b)|url(#)|url(a)|url(#zz)|\
    none|#a|Url(#a) x|url(#a|url( )|url";
const FONTS: &str = "12px serif|italic bold 12px/30px Georgia, serif|bold 2em monospace|700 small-caps 9pt 'X Mono'|12 serif|\
    small sans-serif|/5px x|//|oblique x-large/2 menlo|caption||300 1% courier|italic 5 bold 6px times|inherit|\
    BOLD LARGER 1rem Consolas";
const BASELINES: &str = "auto|alphabetic|baseline|middle|Central|hanging|text-before-edge|before-edge|text-after-edge|after-edge|\
    ideographic|mathematical|top|text-before-edge and|BASELINE";
const IDS: &str = "a|b|c|d|a b||a&amp;b| a |é|a'b";
const CLASSES: &str = "a|b|c|a b|b  c| c\ta |a a|b c d||é|a.b|&#97;";
const SELECTORS: &str = "*|rect|path|g|svg|.a|.b|.c|.a.b|.b.c.a|#a|#b|rect.a|path#a|g.b#c|*.a|*#d|#|.|a.|.é|#a#b|.a.a|g rect|g>rect|\
    a:hover|[x]|x+y|a~b||text|stop|@media x|.a*|&#46;a|unknown|#a\u{301}|tspan.c";
const TEXTS: &str =
    "text| |\n|a &amp; b|&lt;x&gt;|é😀|<!-- c -->|<![CDATA[ <d> &amp; ]]>|<![CDATA[\r\n]]>|a\rb\r\nc|&#10;|<?x y?>";
pub const TOKENS: &str = "<style>|</style>|<g>|</g>|<text>|</text>|/*|*/|{|}|;|:|!|!important|,|url(#a)|<![CDATA[|]]>|&amp;|&#x212A;|\
    id='a'| class=\"a b\"| style='fill:red;|@|\"|'|<|>|/>|%|\r|\u{212A}|é|(|)|#|mix-blend-mode|\u{301}|\u{FB00}|\u{FF11}|\u{663}|\u{A0}|\0";

pub fn one(random: &mut Random, words: &'static str) -> &'static str {
    random.pick(&words.split('|').collect::<Vec<_>>())
}

fn number(random: &mut Random) -> String {
    match random.below(5) {
        0 => one(random, NUMBERS).into(),
        1 | 2 => random.below(400).to_string(),
        _ => format!("{}.{}", random.below(100) as i64 - 20, random.below(10_000)),
    }
}

fn length(random: &mut Random) -> String {
    number(random) + one(random, UNITS)
}

fn list(random: &mut Random, count: usize, item: fn(&mut Random) -> String) -> String {
    let items: Vec<String> = (0..count).map(|_| item(random)).collect();
    items.join(one(random, " |,|, | , |,,|\n"))
}

fn transform(random: &mut Random) -> String {
    let name = one(random, "matrix|translate|scale|rotate|skewX|skewY|Rotate|x");
    let count = if name == "matrix" { 6 } else { random.below(4) };
    format!("{name}({})", list(random, count, number))
}

fn paint(random: &mut Random) -> String {
    match random.below(6) {
        0 => {
            let name = one(random, "rgb|rgba|hsl|HSLA");
            let count = 3 + random.below(2);
            format!("{name}({})", list(random, count, |random| number(random) + one(random, "|%|deg")))
        }
        1 => format!("#{:06x}", random.below(1 << 24)),
        _ => one(random, PAINTS).into(),
    }
}

fn value(random: &mut Random, values: Values) -> String {
    if random.one_in(40) {
        return one(random, "inherit||x|\u{FFFD}|initial").into();
    }
    match values {
        Values::Paint => paint(random),
        Values::Fraction => number(random) + one(random, "||%|x"),
        Values::Length => length(random),
        Values::Lengths => {
            let count = 1 + random.below(5);
            list(random, count, length)
        }
        Values::Link => one(random, LINKS).into(),
        Values::Transform => {
            let count = 1 + random.below(3);
            list(random, count, transform)
        }
        Values::Font => one(random, FONTS).into(),
        Values::Baseline => one(random, BASELINES).into(),
        Values::Words(words) => one(random, words).into(),
    }
}

fn declarations(random: &mut Random) -> String {
    let mut result = String::new();
    for _ in 0..1 + random.below(5) {
        let (name, values) = LOOKS[random.below(LOOKS.len())];
        let value = value(random, values);
        let (gap, mark) = (one(random, "|| |\n"), one(random, "|||||!important| ! important|!"));
        result += &format!("{gap}{name}{gap}:{gap}{value}{mark}{}", one(random, ";|;|;;| ;|;/* ; */|/*:"));
    }
    result
}

fn sheet(random: &mut Random) -> String {
    let mut result = String::new();
    for _ in 0..1 + random.below(5) {
        let count = 1 + random.below(3);
        let selectors = list(random, count, |random| one(random, SELECTORS).into());
        let body = declarations(random);
        result += &match random.below(20) {
            0 => format!("@media x{{{selectors}{{{body}}}}}"),
            1 => format!("@import 'a';{selectors}{{{body}}}"),
            2 => format!("{selectors}{{{body}"),
            3 => format!("/* {selectors} */{selectors}{{{body}}}"),
            _ => format!("{selectors}{{{body}}}\n"),
        };
    }
    result
}

fn escaped(random: &mut Random, text: &str, quote: char) -> String {
    let mut result = String::new();
    for scalar in text.chars() {
        match scalar {
            '<' => result += "&lt;",
            '&' if !text.contains(';') => result += "&amp;",
            _ if scalar == quote => result += if quote == '"' { "&quot;" } else { "&#39;" },
            _ if random.one_in(400) => result += &format!("&#{};", u32::from(scalar)),
            _ => result.push(scalar),
        }
    }
    result
}

fn attribute(random: &mut Random, name: &str, value: &str) -> String {
    let quote = if random.one_in(3) { '\'' } else { '"' };
    let gap = if random.one_in(12) { one(random, " |\n|\t") } else { "" };
    format!(" {name}{gap}={gap}{quote}{gap}{}{gap}{quote}", escaped(random, value, quote))
}

fn start(random: &mut Random, name: &str, prefix: &str) -> String {
    let mut result = format!("<{prefix}{name}");
    let mut names: Vec<&str> = Vec::new();
    for _ in 0..random.below(6) {
        let (name, value) = match random.below(12) {
            0 | 1 => ("id", one(random, IDS).to_string()),
            2 | 3 => ("class", one(random, CLASSES).to_string()),
            4 => ("style", declarations(random)),
            5 => {
                let name = one(random, "href|xlink:href");
                (name, one(random, "#a|#b|#c| #d|a|#||data:image/png;base64,AAAAAAAAAAAA|#zz").into())
            }
            6 | 7 => {
                let name = one(random, PLAIN);
                let count = 1 + random.below(5);
                (name, list(random, count, length))
            }
            _ => {
                let (name, values) = LOOKS[random.below(LOOKS.len())];
                (name, value(random, values))
            }
        };
        if !names.contains(&name) || random.one_in(200) {
            names.push(name);
            result += &attribute(random, name, &value);
        }
    }
    result
}

fn element(random: &mut Random, depth: usize, prefix: &str, result: &mut String) {
    let name = one(random, ELEMENTS);
    result.push_str(&start(random, name, prefix));
    if random.one_in(3) {
        result.push_str("/>");
        return;
    }
    result.push('>');
    if name == "style" {
        let sheet = sheet(random);
        if random.one_in(3) {
            result.push_str(&format!("<![CDATA[{sheet}]]>"));
        } else {
            result.push_str(&escaped(random, &sheet, '\0'));
        }
    }
    for _ in 0..random.below(if depth > 6 { 1 } else { 4 }) {
        if random.one_in(4) {
            result.push_str(one(random, TEXTS));
        }
        element(random, depth + 1, prefix, result);
    }
    if random.one_in(2) {
        result.push_str(one(random, TEXTS));
    }
    result.push_str(&format!("</{prefix}{name}>"));
}

pub fn document(random: &mut Random) -> String {
    let prefix = if random.one_in(12) { one(random, "svg:|é:|x:") } else { "" };
    let mut result = String::new();
    if random.one_in(8) {
        result.push_str(one(random, "\u{FEFF}|<?xml version='1.0'?>\n|<!DOCTYPE svg [<!ENTITY a 'b'>]>|<!-- é -->"));
    }
    result.push_str(&start(random, "svg", prefix));
    if random.one_in(2) && !result.contains("viewBox") {
        let count = if random.one_in(12) { random.below(6) } else { 4 };
        let frame = list(random, count, number);
        result.push_str(&attribute(random, "viewBox", &frame));
        if random.one_in(3) && !result.contains("preserve") {
            let aspect = one(random, "none|xMinYMin|xMaxYMax slice|xMidYMid meet|xMinYMax slice|XMin|defer xMax|slice");
            result.push_str(&attribute(random, "preserveAspectRatio", aspect));
        }
    }
    result.push('>');
    if random.one_in(2) {
        let sheet = sheet(random);
        result.push_str(&format!("<{prefix}style>{}</{prefix}style>", escaped(random, &sheet, '\0')));
    }
    for _ in 0..1 + random.below(5) {
        element(random, 0, prefix, &mut result);
    }
    result.push_str(&format!("</{prefix}svg>"));
    result
}
