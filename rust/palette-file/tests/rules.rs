use telegram_palette_file::{Color, KEYS, Palette, Shade, media, read};

struct Builtin {
    names: Vec<String>,
    palette: Palette,
}

fn builtin(name: &str) -> Builtin {
    let folder = concat!(env!("CARGO_MANIFEST_DIR"), "/../../packages/ColorPalette/Sources/ColorPalette/Palettes");
    let file = read(&std::fs::read(format!("{folder}/{name}.json")).expect("a palette")).expect("read");
    let (names, colors): (Vec<_>, Vec<_>) =
        file.entries.into_iter().map(|(name, color)| (name, Shade::from(color))).unzip();
    let outgoing = file.outgoing.into_iter().map(Shade::from).collect();
    let mut palette = Palette { colors: colors.try_into().expect("a color for every key"), outgoing };
    palette.make_readable();
    Builtin { names, palette }
}

impl Builtin {
    fn place(&self, name: &str) -> usize {
        self.names.iter().position(|known| known == name).expect("a key")
    }

    fn answer(&self, changes: impl Iterator<Item = (usize, Shade)>, outgoing: &[Shade]) -> String {
        let mut groups: Vec<(String, Vec<&str>)> = Vec::new();
        for (place, shade) in changes {
            let (hex, name) = (shade.hex(), self.names[place].as_str());
            match groups.iter_mut().find(|group| group.0 == hex) {
                Some(group) => group.1.push(name),
                None => groups.push((hex, vec![name])),
            }
        }
        groups.push(("outgoing".to_owned(), Vec::new()));
        let mut words: Vec<String> = groups.iter().map(|(hex, names)| format!("{hex} {}", names.join(" "))).collect();
        words.extend(outgoing.iter().map(Shade::hex));
        words.join(" ").split_whitespace().collect::<Vec<_>>().join(" ")
    }

    fn plain(mut self, own: Shade, paper: Shade) -> Builtin {
        self.palette.colors = [own; KEYS];
        for name in ["background", "bubbleBackground_incoming"] {
            let place = self.place(name);
            self.palette.colors[place] = paper;
        }
        self.palette.outgoing = vec![paper, paper];
        self
    }

    fn with_accent(&self, accent: u32, messages: &[u32], is_day_classic: bool, is_tinted: bool) -> String {
        let mut palette = self.palette.clone();
        let messages: Vec<Shade> = messages.iter().map(|&rgb| shade(rgb, 1.0)).collect();
        palette.take_accent(shade(accent, 1.0), &messages, is_day_classic, is_tinted);
        self.answer(palette.changes(&self.palette.colors), &palette.outgoing)
    }
}

fn shade(rgb: u32, alpha: f64) -> Shade {
    let [_, red, green, blue] = rgb.to_be_bytes().map(|byte| f64::from(byte) / 255.0);
    Color { red, green, blue, alpha }.into()
}

fn words(text: &str) -> String {
    text.split_whitespace().collect::<Vec<_>>().join(" ")
}

#[test]
fn an_accent_gives_the_classic_palette_pale_bubbles() {
    let classic = builtin("dayClassic");
    assert_eq!(classic.with_accent(0x6341b0, &[], true, false), words(CLASSIC));
    assert_eq!(classic.with_accent(0x808080, &[], true, false), words(GRAY));
    assert_eq!(classic.with_accent(0x000000, &[], true, false), words(BLACK));
}

#[test]
fn an_accent_tints_a_tinted_palette() {
    assert_eq!(builtin("nightAccent").with_accent(0xffd61a, &[], false, true), words(NIGHT));
    assert_eq!(builtin("dayClassic").with_accent(0x080303, &[], true, true), words(DARK));
}

#[test]
fn bubbles_keep_their_own_colors_beside_an_accent() {
    let day = builtin("day");
    assert_eq!(day.with_accent(0x6341b0, &[0xf8ebe3, 0x191931], false, false), words(MESSAGES));
    assert_eq!(day.with_accent(0x6341b0, &[0xc2c2c2], false, false), words(EDGE));
}

#[test]
fn an_accent_that_is_the_background_is_replaced() {
    assert_eq!(builtin("day").with_accent(0xffffff, &[], false, false), words(WHITE));
}

#[test]
fn a_bubble_over_a_picture_has_three_colors_and_a_highlight() {
    let (blank, fill) = (shade(0x010203, 1.0), shade(0x6341b0, 1.0));
    let changes = media(fill, Shade::WHITE, shade(0xffd60a, 1.0));
    let mut palette = builtin("day").plain(blank, blank);
    let before = palette.palette.colors;
    changes.for_each(|(place, shade)| palette.palette.colors[place] = shade);
    assert_eq!(palette.answer(palette.palette.changes(&before), &[fill]), words(MEDIA));
}

#[test]
fn what_can_not_be_read_is_replaced() {
    let on_gray = SAME.replace("#000000", "#ffffff").replace("#d8c0e0", "#b2b2b2");
    for (own, paper, answer) in [
        (0xd8c0e0, 0xd8c0e0, SAME),
        (0xd8c0e1, 0xd8c0e0, SAME),
        (0xd7c0e0, 0xd8c0e0, "outgoing #d8c0e0 #d8c0e0"),
        (0xb2b2b2, 0xb2b2b2, &on_gray),
        (0xb3b3b3, 0xb3b3b3, &SAME.replace("#d8c0e0", "#b3b3b3")),
    ] {
        let plain = builtin("day").plain(shade(own, 1.0), shade(paper, 1.0));
        let mut palette = plain.palette.clone();
        palette.make_readable();
        assert_eq!(plain.answer(palette.changes(&plain.palette.colors), &palette.outgoing), words(answer));
    }
}

#[test]
fn base_colors_are_opaque_and_the_others_not_too_faint() {
    let faint = builtin("day").plain(shade(0x336699, 0.2), shade(0xffffff, 0.2));
    let mut palette = faint.palette.clone();
    palette.make_readable();
    let (opaque, raised): (Vec<_>, Vec<_>) =
        palette.changes(&faint.palette.colors).partition(|(_, shade)| shade.alpha == 1.0);
    assert_eq!(faint.answer(opaque.into_iter(), &palette.outgoing), words(FAINT));
    assert!(raised.iter().all(|(_, raised)| *raised == shade(0x336699, 0.6)));
    let kept: Vec<&str> =
        (0..KEYS).filter(|&at| palette.colors[at].alpha == 0.2).map(|at| faint.names[at].as_str()).collect();
    assert_eq!(kept.join(" "), words(KEPT));
}

#[test]
fn blending_answers_in_generic_rgb() {
    let close = |own: [f64; 3], expected: [f64; 3]| {
        assert!(own.iter().zip(expected).all(|(own, expected)| (own - expected).abs() < 1e-12), "{own:?}");
    };
    let first = shade(0x000001, 1.0).blended(0.5, &shade(0x010000, 1.0));
    close([first.red, first.green, first.blue], [0.002367169792994597, 0.0, 0.002424439021429005]);
    close(first.standard(), [0.0019622905944873758, 0.00010088760555073423, 0.0019606243388442597]);
    let second = first.blended(0.25, &shade(0x6341b0, 1.0));
    close([second.red, second.green, second.blue], [0.07951537543500559, 0.0408590619658265, 0.1588585662642789]);
    close(second.standard(), [0.10439950549549595, 0.05490625492818823, 0.21075044787865915]);
    assert!(first.is_generic && second.is_generic && !Shade::WHITE.blended(0.5, &Shade::WHITE).is_generic);
}

const CLASSIC: &str = "
    #6341b0 link accent accentSelect accentIcon badge fileActivityBackground fileActivityBackgroundBubble_incoming
      waveformForeground waveformForegroundBubble_incoming webPreviewActivity chatReplyTitle
      chatReplyTitleBubble_incoming
    #fff6ff selectTextBubble_outgoing
    #d7cdee:0.70 bubbleBorder_outgoing
    #462783 grayTextBubble_outgoing linkBubble_outgoing fileActivityBackgroundBubble_outgoing
      webPreviewActivityBubble_outgoing
    #462783:0.80 grayIconBubble_outgoing accentIconBubble_outgoing waveformForegroundBubble_outgoing
      chatReplyTitleBubble_outgoing chatReplyTextDisabledBubble_outgoing
    #6341b0:0.60 waveformBackgroundBubble_incoming
    #462783:0.60 waveformBackgroundBubble_outgoing
    #c7bcd7 bubbleBackgroundHighlight_outgoing
    outgoing #d7cdee
";

const GRAY: &str = "
    #808080 link accent accentSelect accentIcon badge fileActivityBackground fileActivityBackgroundBubble_incoming
      waveformForeground waveformForegroundBubble_incoming webPreviewActivity chatReplyTitle
      chatReplyTitleBubble_incoming
    #c7c7c7 selectTextBubble_outgoing
    #e4e4e4:0.70 bubbleBorder_outgoing
    #7d7d7d grayTextBubble_outgoing linkBubble_outgoing fileActivityBackgroundBubble_outgoing
      webPreviewActivityBubble_outgoing
    #7d7d7d:0.80 grayIconBubble_outgoing accentIconBubble_outgoing waveformForegroundBubble_outgoing
      chatReplyTitleBubble_outgoing chatReplyTextDisabledBubble_outgoing
    #808080:0.60 waveformBackgroundBubble_incoming
    #7d7d7d:0.60 waveformBackgroundBubble_outgoing
    #cdcdcd bubbleBackgroundHighlight_outgoing
    outgoing #e4e4e4
";

const BLACK: &str = "
    #000000 link accent accentSelect accentIcon badge fileActivityBackground fileActivityBackgroundBubble_incoming
      waveformForeground waveformForegroundBubble_incoming webPreviewActivity chatReplyTitle
      chatReplyTitleBubble_incoming
    #fdfdfd selectTextBubble_outgoing
    #d3d3d3:0.70 bubbleBorder_outgoing
    #747474 grayTextBubble_outgoing linkBubble_outgoing fileActivityBackgroundBubble_outgoing
      webPreviewActivityBubble_outgoing
    #747474:0.80 grayIconBubble_outgoing accentIconBubble_outgoing waveformForegroundBubble_outgoing
      chatReplyTitleBubble_outgoing chatReplyTextDisabledBubble_outgoing
    #000000:0.60 waveformBackgroundBubble_incoming
    #747474:0.60 waveformBackgroundBubble_outgoing
    #bebebe bubbleBackgroundHighlight_outgoing
    outgoing #d3d3d3
";

const NIGHT: &str = "
    #403a1e background
    #ffd61a link accent accentSelect accentIcon badge fileActivityBackground fileActivityBackgroundBubble_incoming
      waveformForeground waveformForegroundBubble_incoming webPreviewActivity chatReplyTitle
      chatReplyTitleBubble_incoming
    #4d4624 border
    #2e2a16 grayBackground grayForeground
    #4d4625 selectMessage
    #000000 monospacedPreBubble_outgoing monospacedCodeBubble_outgoing textBubble_outgoing
      chatReplyTextEnabledBubble_outgoing
    #ffff1f selectTextBubble_outgoing
    #474223 bubbleBackground_incoming
    #61592f bubbleBorder_incoming bubbleBackgroundHighlight_incoming
    #ffd61a:0.70 bubbleBorder_outgoing
    #8c7400 grayTextBubble_outgoing linkBubble_outgoing fileActivityBackgroundBubble_outgoing
      webPreviewActivityBubble_outgoing
    #8c7400:0.80 grayIconBubble_outgoing accentIconBubble_outgoing waveformForegroundBubble_outgoing
      chatReplyTitleBubble_outgoing chatReplyTextDisabledBubble_outgoing
    #ffffff fileActivityForegroundBubble_incoming fileActivityForegroundBubble_outgoing
    #ffd61a:0.60 waveformBackgroundBubble_incoming
    #8c7400:0.60 waveformBackgroundBubble_outgoing
    #e6c82c bubbleBackgroundHighlight_outgoing
    #242111 chatBackground
    #292514 listBackground
    #3b361c grayHighlight
    outgoing #ffd61a
";

const DARK: &str = "
    #0b0707 background grayHighlight
    #080303 link accent accentSelect accentIcon badge fileActivityBackground fileActivityBackgroundBubble_incoming
      fileActivityForegroundBubble_outgoing waveformForeground waveformForegroundBubble_incoming webPreviewActivity
      chatReplyTitle chatReplyTitleBubble_incoming
    #0e0909 border selectMessage
    #080505 grayBackground grayForeground
    #ffffff monospacedPreBubble_outgoing monospacedCodeBubble_outgoing grayTextBubble_outgoing
      grayIconBubble_outgoing accentIconBubble_outgoing linkBubble_outgoing textBubble_outgoing
      fileActivityBackgroundBubble_outgoing webPreviewActivityBubble_outgoing chatReplyTitleBubble_outgoing
      chatReplyTextEnabledBubble_outgoing chatReplyTextDisabledBubble_outgoing
    #0d0808 bubbleBackground_incoming
    #110b0b bubbleBorder_incoming bubbleBackgroundHighlight_incoming
    #d3b6b6:0.70 bubbleBorder_outgoing
    #080303:0.60 waveformBackgroundBubble_incoming
    #ffffff:0.60 waveformBackgroundBubble_outgoing waveformForegroundBubble_outgoing
    #bea6a6 bubbleBackgroundHighlight_outgoing
    #060404 chatBackground
    #070505 listBackground
    outgoing #d3b6b6
";

const MESSAGES: &str = "
    #6341b0 link accent accentSelect accentIcon badge fileActivityBackground fileActivityBackgroundBubble_incoming
      waveformForeground waveformForegroundBubble_incoming webPreviewActivity chatReplyTitle
      chatReplyTitleBubble_incoming
    #000000 monospacedPreBubble_outgoing monospacedCodeBubble_outgoing textBubble_outgoing
      chatReplyTextEnabledBubble_outgoing
    #ffffff selectTextBubble_outgoing fileActivityForegroundBubble_outgoing
    #978f93:0.70 bubbleBorder_outgoing
    #88654e grayTextBubble_outgoing linkBubble_outgoing fileActivityBackgroundBubble_outgoing
      webPreviewActivityBubble_outgoing
    #88654e:0.80 grayIconBubble_outgoing accentIconBubble_outgoing waveformForegroundBubble_outgoing
      chatReplyTitleBubble_outgoing chatReplyTextDisabledBubble_outgoing
    #6341b0:0.60 waveformBackgroundBubble_incoming
    #88654e:0.60 waveformBackgroundBubble_outgoing
    #dfd5ce bubbleBackgroundHighlight_outgoing
    outgoing #f8ebe3 #191931
";

const EDGE: &str = "
    #6341b0 link accent accentSelect accentIcon badge fileActivityBackground fileActivityBackgroundBubble_incoming
      waveformForeground waveformForegroundBubble_incoming webPreviewActivity chatReplyTitle
      chatReplyTitleBubble_incoming
    #000000 monospacedPreBubble_outgoing monospacedCodeBubble_outgoing textBubble_outgoing
      chatReplyTextEnabledBubble_outgoing
    #e9e9e9 selectTextBubble_outgoing
    #c2c2c2:0.70 bubbleBorder_outgoing
    #6b6b6b grayTextBubble_outgoing linkBubble_outgoing fileActivityBackgroundBubble_outgoing
      webPreviewActivityBubble_outgoing
    #6b6b6b:0.80 grayIconBubble_outgoing accentIconBubble_outgoing waveformForegroundBubble_outgoing
      chatReplyTitleBubble_outgoing chatReplyTextDisabledBubble_outgoing
    #ffffff fileActivityForegroundBubble_outgoing
    #6341b0:0.60 waveformBackgroundBubble_incoming
    #6b6b6b:0.60 waveformBackgroundBubble_outgoing
    #afafaf bubbleBackgroundHighlight_outgoing
    outgoing #c2c2c2
";

const WHITE: &str = "
    #000000 link accent accentSelect accentIcon monospacedPreBubble_outgoing monospacedCodeBubble_outgoing
      textBubble_outgoing chatReplyTextEnabledBubble_outgoing
    #ffffff badge fileActivityBackground fileActivityBackgroundBubble_incoming fileActivityForegroundBubble_outgoing
      waveformForeground waveformForegroundBubble_incoming webPreviewActivity chatReplyTitle
      chatReplyTitleBubble_incoming
    #dedede selectTextBubble_outgoing
    #ffffff:0.70 bubbleBorder_outgoing
    #8c8c8c grayTextBubble_outgoing linkBubble_outgoing fileActivityBackgroundBubble_outgoing
      webPreviewActivityBubble_outgoing
    #8c8c8c:0.80 grayIconBubble_outgoing accentIconBubble_outgoing waveformForegroundBubble_outgoing
      chatReplyTitleBubble_outgoing chatReplyTextDisabledBubble_outgoing
    #ffffff:0.60 waveformBackgroundBubble_incoming
    #8c8c8c:0.60 waveformBackgroundBubble_outgoing
    #e6e6e6 bubbleBackgroundHighlight_outgoing
    outgoing #ffffff
";

const MEDIA: &str = "
    #6341b0 background bubbleBackground_incoming bubbleBorder_incoming bubbleBorder_outgoing
      fileActivityForegroundBubble_incoming fileActivityForegroundBubble_outgoing chatBackground listBackground
    #ffffff text monospacedPreBubble_incoming monospacedPreBubble_outgoing monospacedCodeBubble_incoming
      monospacedCodeBubble_outgoing textBubble_incoming textBubble_outgoing chatReplyTextEnabledBubble_incoming
      chatReplyTextEnabledBubble_outgoing
    #ffd60a grayText link accent accentSelect accentIcon grayTextBubble_incoming grayTextBubble_outgoing
      grayIconBubble_incoming grayIconBubble_outgoing accentIconBubble_incoming accentIconBubble_outgoing
      linkBubble_incoming linkBubble_outgoing fileActivityBackgroundBubble_incoming
      fileActivityBackgroundBubble_outgoing waveformForegroundBubble_incoming waveformForegroundBubble_outgoing
      webPreviewActivity webPreviewActivityBubble_incoming webPreviewActivityBubble_outgoing
      chatReplyTitleBubble_incoming chatReplyTitleBubble_outgoing chatReplyTextDisabledBubble_incoming
      chatReplyTextDisabledBubble_outgoing
    #795bba bubbleBackgroundHighlight_incoming bubbleBackgroundHighlight_outgoing
    outgoing #6341b0
";

const SAME: &str = "
    #000000 text grayText link accent accentSelect grayIcon accentIcon grayTextBubble_incoming
      grayTextBubble_outgoing grayIconBubble_incoming grayIconBubble_outgoing accentIconBubble_incoming
      accentIconBubble_outgoing textBubble_incoming textBubble_outgoing
    outgoing #d8c0e0 #d8c0e0
";

const FAINT: &str = "
    #ffffff background bubbleBackground_incoming
    #336699 text grayText link accent grayBackground grayForeground grayTextBubble_incoming grayTextBubble_outgoing
      linkBubble_incoming linkBubble_outgoing textBubble_incoming textBubble_outgoing chatBackground
    outgoing #ffffff #ffffff
";

const KEPT: &str = "
    selectMessage selectMessageBubble listBackground listGrayText grayHighlight focusAnimationColor premium vibrant
";
