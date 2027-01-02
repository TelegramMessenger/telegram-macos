use telegram_document_text::html::{self, Html, style};

const NAMES: &str = "\
AElig:c6 Aacute:c1 Acirc:c2 Agrave:c0 Alpha:391 Aring:c5 Atilde:c3 Auml:c4 Beta:392 Ccedil:c7 Chi:3a7 \
Dagger:2021 Delta:394 ETH:d0 Eacute:c9 Ecirc:ca Egrave:c8 Epsilon:395 Eta:397 Euml:cb Gamma:393 Iacute:cd \
Icirc:ce Igrave:cc Iota:399 Iuml:cf Kappa:39a Lambda:39b Mu:39c Ntilde:d1 Nu:39d OElig:152 Oacute:d3 Ocirc:d4 \
Ograve:d2 Omega:3a9 Omicron:39f Oslash:d8 Otilde:d5 Ouml:d6 Phi:3a6 Pi:3a0 Prime:2033 Psi:3a8 Rho:3a1 \
Scaron:160 Sigma:3a3 THORN:de Tau:3a4 Theta:398 Uacute:da Ucirc:db Ugrave:d9 Upsilon:3a5 Uuml:dc Xi:39e \
Yacute:dd Yuml:178 Zeta:396 aacute:e1 acirc:e2 acute:b4 aelig:e6 agrave:e0 alefsym:2135 alpha:3b1 amp:26 \
and:2227 ang:2220 apos:27 aring:e5 asymp:2248 atilde:e3 auml:e4 bdquo:201e beta:3b2 brvbar:a6 bull:2022 \
cap:2229 ccedil:e7 cedil:b8 cent:a2 chi:3c7 circ:2c6 clubs:2663 cong:2245 copy:a9 crarr:21b5 cup:222a \
curren:a4 dArr:21d3 dagger:2020 darr:2193 deg:b0 delta:3b4 diams:2666 divide:f7 eacute:e9 ecirc:ea egrave:e8 \
empty:2205 emsp:2003 ensp:2002 epsilon:3b5 equiv:2261 eta:3b7 eth:f0 euml:eb euro:20ac exist:2203 fnof:192 \
forall:2200 frac12:bd frac14:bc frac34:be frasl:2044 gamma:3b3 ge:2265 gt:3e hArr:21d4 harr:2194 hearts:2665 \
hellip:2026 iacute:ed icirc:ee iexcl:a1 igrave:ec image:2111 infin:221e int:222b iota:3b9 iquest:bf isin:2208 \
iuml:ef kappa:3ba lArr:21d0 lambda:3bb lang:27e8 laquo:ab larr:2190 lceil:2308 ldquo:201c le:2264 lfloor:230a \
lowast:2217 loz:25ca lrm:200e lsaquo:2039 lsquo:2018 lt:3c macr:af mdash:2014 micro:b5 middot:b7 minus:2212 \
mu:3bc nabla:2207 nbsp:a0 ndash:2013 ne:2260 ni:220b not:ac notin:2209 nsub:2284 ntilde:f1 nu:3bd oacute:f3 \
ocirc:f4 oelig:153 ograve:f2 oline:203e omega:3c9 omicron:3bf oplus:2295 or:2228 ordf:aa ordm:ba oslash:f8 \
otilde:f5 otimes:2297 ouml:f6 para:b6 part:2202 permil:2030 perp:22a5 phi:3c6 pi:3c0 piv:3d6 plusmn:b1 \
pound:a3 prime:2032 prod:220f prop:221d psi:3c8 quot:22 rArr:21d2 radic:221a rang:27e9 raquo:bb rarr:2192 \
rceil:2309 rdquo:201d real:211c reg:ae rfloor:230b rho:3c1 rlm:200f rsaquo:203a rsquo:2019 sbquo:201a \
scaron:161 sdot:22c5 sect:a7 shy:ad sigma:3c3 sigmaf:3c2 sim:223c spades:2660 sub:2282 sube:2286 sum:2211 \
sup:2283 sup1:b9 sup2:b2 sup3:b3 supe:2287 szlig:df tau:3c4 there4:2234 theta:3b8 thetasym:3d1 thinsp:2009 \
thorn:fe tilde:2dc times:d7 trade:2122 uArr:21d1 uacute:fa uarr:2191 ucirc:fb ugrave:f9 uml:a8 upsih:3d2 \
upsilon:3c5 uuml:fc weierp:2118 xi:3be yacute:fd yen:a5 yuml:ff zeta:3b6 zwj:200d zwnj:200c";

fn read(source: &str, sanitized: bool) -> Html {
    html::read(source.as_bytes(), sanitized, |_| true).unwrap()
}

fn text(source: &str) -> String {
    String::from_utf8(read(source, false).text).unwrap()
}

fn links(source: &str) -> String {
    String::from_utf8(read(source, false).links).unwrap()
}

#[test]
fn a_space_before_a_link_keeps_its_own_style() {
    let source = "Hello 😀 <a href=\"https://example.org\"><b>Привет</b></a><img src=\"https://example.org/x.png\">!";
    for sanitized in [false, true] {
        let page = read(source, sanitized);
        assert_eq!(page.text, "Hello 😀 Привет!".as_bytes());
        let run = page.runs.iter().find(|run| run.link.is_some()).unwrap();
        assert!(run.style & style::BOLD != 0);
        assert_eq!((run.location, run.length), (9, 6));
        assert_eq!(&page.links[run.link.unwrap().range()], b"https://example.org");
    }
}

#[test]
fn spaces_and_references_keep_their_places_among_letters() {
    for (source, expected) in [
        ("a  b \n\t c\u{c}d", "a b c d"),
        ("<p> ё  <b> 👍 </b> й</p>", "ё 👍 й\n"),
        ("a\u{a0} \u{a0}b\u{2028}c", "a\u{a0} \u{a0}b\u{2028}c"),
        ("<pre>a  b\n\tё</pre>", "a  b\n\tё\n"),
        ("a&#32;&#32;b&Tab;", "a b"),
        ("x &lt; y &amp;&amp; z", "x < y && z"),
        ("1 < 2 & 3 <4", "1 < 2 & 3 <4"),
        ("&thetasym;&Alpha;&notit;&not;&copyx", "ϑΑ&notit;¬©x"),
        ("&unknown;&#x1F44D;&#0;&#150;", "&unknown;👍\u{fffd}–"),
        ("e\u{301}&#x301;<i>\u{301}</i>", "e\u{301}\u{301}\u{301}"),
        ("<TABLE><Tr><tD>1<td>ж</TABLE>z", "1\tж\nz"),
        ("a<!-- > -- -->b<?x?>c<script>ж<b></SCRIPT >d", "abcd"),
    ] {
        let page = read(source, false);
        let text = String::from_utf8(page.text).unwrap();
        assert_eq!(text, expected, "{source}");
        let units: u32 = page.runs.iter().map(|run| run.length).sum();
        assert_eq!(units as usize, text.encode_utf16().count(), "{source}");
    }
}

#[test]
fn styles_and_links_are_read_from_attributes() {
    let bold = |source: &str| -> Vec<bool> {
        read(source, false).runs.iter().map(|run| run.style & style::BOLD != 0).collect()
    };
    for css in
        ["font-weight:bold", " FONT-WEIGHT : 700", "color:red;\tfont-weight:600!important", "\u{a0}font-weight:bolder"]
    {
        assert_eq!(bold(&format!("<span STYLE='{css}'>ж</span>")), [true], "{css}");
    }
    assert_eq!(bold("<span style=\"\u{301}font-weight:bold\">ж</span>"), [false]);
    assert_eq!(
        links("<a title='>' HREF=\"http://e.com/ж?a=1&amp;b&copy=2&lt;\">x</a>"),
        "http://e.com/ж?a=1&b&copy=2<"
    );
    assert_eq!(links("<a href=\"http://e.com/x?a=1&copy=2\">x</a>"), "http://e.com/x?a=1&copy=2");
    assert_eq!(links("<a href=\"http://e.com/?a=1&amp;b&copy;\">c</a>"), "http://e.com/?a=1&b\u{a9}");
}

#[test]
fn the_length_of_an_attribute_is_counted_in_characters_not_bytes() {
    for unit in ["a", "ж", "👍"] {
        for (count, is_kept) in [(8_192, true), (8_193, false)] {
            let source = format!("<b title=\"{}\" style=\"font-style:italic\">x</b>", unit.repeat(count));
            let italic: Vec<_> = read(&source, false).runs.iter().map(|run| run.style & style::ITALIC != 0).collect();
            assert_eq!(italic, [is_kept], "{unit} {count}");
        }
    }
}

#[test]
fn all_html4_names_decode_as_in_a_browser() {
    let mut count = 0;
    for pair in NAMES.split_whitespace() {
        let (name, code) = pair.split_once(':').unwrap();
        let expected = char::from_u32(u32::from_str_radix(code, 16).unwrap()).unwrap();
        assert_eq!(text(&format!("&{name};")), expected.to_string(), "{name}");
        count += 1;
    }
    assert_eq!(count, 253);
}

#[test]
fn numeric_references_without_a_semicolon_decode_as_in_a_browser() {
    assert_eq!(text("&#233; &#233 &#xE9; &#xe9 &#X1F44D"), "é é é é \u{1f44d}");
    assert_eq!(text("&#0; &#x0; &#x110000;"), "\u{fffd} \u{fffd} \u{fffd}");
    assert_eq!(text("a&#x41=b"), "aA=b");
}

#[test]
fn the_windows_1252_range_decodes_as_in_a_browser() {
    let expected = "\u{20ac}\u{81}\u{201a}\u{192}\u{201e}\u{2026}\u{2020}\u{2021}\u{2c6}\u{2030}\u{160}\u{2039}\u{152}\u{8d}\
\u{17d}\u{8f}\u{90}\u{2018}\u{2019}\u{201c}\u{201d}\u{2022}\u{2013}\u{2014}\u{2dc}\u{2122}\u{161}\u{203a}\u{153}\u{9d}\
\u{17e}\u{178}";
    assert_eq!(expected.chars().count(), 32);
    for (code, character) in (0x80..).zip(expected.chars()) {
        assert_eq!(text(&format!("&#{code};")), character.to_string(), "{code}");
        assert_eq!(text(&format!("&#{code}")), character.to_string(), "{code} without a semicolon");
    }
}

#[test]
fn conditional_comments_declarations_and_malformed_comments_are_left_out() {
    for (source, expected) in [
        ("a<!-- comment -->b", "ab"),
        ("a<!-->b", "ab"),
        ("a<!--->b", "ab"),
        ("a<!-- --!>b", "ab"),
        ("a<!DOCTYPE html>b", "ab"),
        ("<![if !supportLists]>a<![endif]>", "a"),
        ("<![if !IE]>b<![endif]>", "b"),
        ("<?xml:namespace prefix = v ns = \"urn:schemas-microsoft-com:office:office\" />c", "c"),
        ("<?processing instructions end?>d", "d"),
    ] {
        assert_eq!(text(source), expected, "{source}");
    }
}

#[test]
fn every_br_is_a_line_break() {
    for source in ["a<br>b", "a<Br>b", "a<br >b", "a<br/>b"] {
        assert_eq!(text(source), "a\nb", "{source}");
    }
    assert_eq!(text("a<br><br>b"), "a\n\nb");
}

#[test]
fn styles_given_by_a_class_are_kept_as_excel_writes_them() {
    let page = read(
        r#"<html><head><style><!--table {mso-list-separator:"{";} td {font-weight:400;}
.xl65 {mso-style-parent:style0; font-weight:700;}
.xl66 {font-style:italic; text-decoration:line-through;}
td.xl67 {text-decoration:underline;}
@media print {.xl68 {font-weight:700;}}
--></style></head><body><table><tr><td class=xl65>Total</td><td class="xl66">old</td></tr>
<tr><td class=xl67>sum</td><td class=xl65 style="font-weight:400">ten</td></tr>
<tr><td class=xl68>end</td><td><p class=xl67>two</p></td></tr></table></body></html>"#,
        false,
    );
    assert_eq!(page.text, b"Total\told\nsum\tten\nend\ttwo\n");
    let styled: Vec<(u32, u32, u8)> =
        page.runs.iter().filter(|run| run.style != 0).map(|run| (run.location, run.length, run.style)).collect();
    assert_eq!(styled, [(0, 5, style::BOLD), (6, 3, style::ITALIC | style::STRIKETHROUGH), (10, 3, style::UNDERLINE)]);
}

#[test]
fn the_wingdings_characters_word_types_are_pasted_as_the_signs_they_show() {
    let page = text(
        "<p>Done <span style='font-family:Wingdings;mso-char-type:symbol;mso-symbol-font-family:Wingdings'>\
<span style='mso-char-type:symbol;mso-symbol-font-family:Wingdings'>J</span></span> then \
<span style='mso-char-type:symbol;mso-symbol-font-family:Wingdings'>&agrave;</span> J \
<span style='mso-char-type:symbol;mso-symbol-font-family:\"Wingdings 2\"'>J</span></p>",
    );
    assert_eq!(page, "Done \u{263a} then \u{2192} J J\n");
}

#[test]
fn comments_written_in_a_word_document_are_not_pasted_with_its_text() {
    let page = text(
        r##"<ul><li><a style='mso-comment-reference:A_1'>ship it</a><span class=MsoCommentReference><span
style='font-size:8.0pt'><![if !supportAnnotations]><a class=msocomanchor href="#_msocom_1">[A1]</a><![endif]><span
style='mso-special-character:comment'>&nbsp;</span></span></span></li></ul>
<div style='mso-element:comment-list'><![if !supportAnnotations]><hr class=msocomoff><![endif]>
<div style='mso-element:comment'><div class=msocomtxt><p class=MsoCommentText><span class=MsoCommentReference><span
style='mso-special-character:comment'>&nbsp;</span></span>not before Friday</p></div></div></div><p>done</p>"##,
    );
    assert_eq!(page, "\u{2022} ship it\ndone\n");
}
