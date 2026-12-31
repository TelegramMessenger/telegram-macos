use std::collections::HashMap;
use telegram_canvas_editing::{
    Ask, Bubble, Color, Command, Content, Handle, Item, Outcome, Session, Setup, Shape, Stroke, StrokeEffect,
    Look, Text, Tool, ToolSettings, Touch, Vector,
};

const TOOLS: [&str; 6] = ["pen", "arrow", "marker", "neon", "blur", "eraser"];
const ACTIONS: [&str; 9] = ["draw", "drawArrow", "clear", "marker", "neon", "blur", "fill", "eraseAll", "blurAll"];
const SHAPES: [&str; 5] = ["rectangle", "ellipse", "star", "bubble", "arrow"];
const BADGES: [&str; 4] = ["white", "black", "transparent", "custom"];

fn h(value: f64) -> String {
    format!("x{:016x}", value.to_bits())
}

fn hs(values: &[f64]) -> String {
    values.iter().map(|&value| h(value)).collect::<Vec<_>>().join(",")
}

fn hc(color: Color) -> String {
    hs(&[color.red, color.green, color.blue, color.alpha])
}

fn number(word: &str) -> f64 {
    f64::from_bits(u64::from_str_radix(word.trim_start_matches('x'), 16).expect(word))
}

fn numbers(word: &str) -> Vec<f64> {
    word.split(',').map(number).collect()
}

fn pair(word: &str) -> [f64; 2] {
    let values = numbers(word);
    [values[0], values[1]]
}

fn color(word: &str) -> Color {
    let v = numbers(word);
    Color { red: v[0], green: v[1], blue: v[2], alpha: v[3] }
}

fn fields(line: &str) -> HashMap<&str, &str> {
    line.split(' ').filter_map(|word| word.split_once('=')).collect()
}

fn index(names: &[&str], name: &str) -> u8 {
    names.iter().position(|&n| n == name).expect(name) as u8
}

fn list(items: Vec<String>) -> String {
    if items.is_empty() { "-".to_owned() } else { items.join(",") }
}

fn text(word: &str) -> String {
    let hex = word.trim_start_matches("s:");
    let bytes = (0..hex.len() / 2).map(|i| u8::from_str_radix(&hex[i * 2..i * 2 + 2], 16).unwrap()).collect();
    String::from_utf8(bytes).unwrap()
}

#[derive(Clone)]
struct Painted {
    stroke: Stroke,
    points: Vec<[f64; 2]>,
}

struct Replay {
    session: Session,
    elements: i64,
    payloads: u64,
    next_stroke: u64,
    names: Vec<u64>,
    painted: HashMap<u64, Painted>,
    draft: Option<Painted>,
    templates: HashMap<u64, bool>,
    printed: HashMap<i64, String>,
    toolstates: String,
}

impl Replay {
    fn element(&mut self, line: &str) -> Item {
        let mut words = line.split(' ');
        let id = words.nth(1).unwrap().trim_start_matches('e').parse().unwrap();
        let f = fields(line);
        let line_width = || number(f["line"]);
        let mut payload = 0;
        let mut badge = |replay: &mut Self| {
            replay.payloads += 1;
            payload = replay.payloads;
        };
        let content = match f["kind"] {
            "text" => Content::Text(Text {
                style: f["style"].parse().unwrap(),
                font: f["font"].parse().unwrap(),
                alignment: f["align"].parse().unwrap(),
                color: color(f["color"]),
                font_size: number(f["fontSize"]),
                width: number(f["width"]),
                string: text(f["s"]).into(),
            }),
            "shape" => Content::Shape(Shape {
                kind: f["type"].parse().unwrap(),
                draw: f["draw"].parse().unwrap(),
                color: color(f["color"]),
                line_width: line_width(),
                size: pair(f["size"]),
            }),
            "bubble" => Content::Bubble(Bubble {
                draw: f["draw"].parse().unwrap(),
                color: color(f["color"]),
                line_width: line_width(),
                size: pair(f["size"]),
                tail: pair(f["tail"]),
            }),
            "vector" => Content::Vector(Vector {
                kind: f["type"].parse().unwrap(),
                color: color(f["color"]),
                line_width: line_width(),
                start: pair(f["start"]),
                end: pair(f["end"]),
                mid: pair(f["mid"]),
            }),
            "sticker" => {
                badge(self);
                Content::Sticker { base: pair(f["size"]), camera_inset: f["camera"] == "1" }
            }
            "reaction" => {
                badge(self);
                self.templates.insert(self.payloads, f["template"] == "1");
                Content::Reaction { dark: f["dark"] == "1" }
            }
            kind => {
                badge(self);
                let color = color(f["color"]);
                let custom = (color != Color::WHITE).then_some(color);
                let look = Look { style: index(&BADGES, f["style"]), custom };
                match kind {
                    "location" => Content::Location(look),
                    "link" => Content::Link { look, preview: false },
                    _ => Content::Weather(look),
                }
            }
        };
        Item {
            id,
            payload,
            position: pair(f["pos"]),
            scale: number(f["scale"]),
            rotation: number(f["rot"]),
            mirrored: f["mirror"] == "1",
            reference: pair(f["ref"]),
            measured: pair(f["box"]),
            content,
        }
    }

    fn line(&self, item: &Item) -> String {
        let content = match &item.content {
            Content::Text(t) => format!(
                "s=s:{} style={} font={} align={} color={} fontSize={} width={}",
                t.string.bytes().map(|b| format!("{b:02x}")).collect::<String>(),
                t.style,
                t.font,
                t.alignment,
                hc(t.color),
                h(t.font_size),
                h(t.width)
            ),
            Content::Shape(v) => format!(
                "type={} draw={} color={} line={} size={}",
                v.kind,
                v.draw,
                hc(v.color),
                h(v.line_width),
                hs(&v.size)
            ),
            Content::Bubble(v) => format!(
                "draw={} color={} line={} size={} tail={}",
                v.draw,
                hc(v.color),
                h(v.line_width),
                hs(&v.size),
                hs(&v.tail)
            ),
            Content::Vector(v) => format!(
                "type={} color={} line={} start={} end={} mid={}",
                v.kind,
                hc(v.color),
                h(v.line_width),
                hs(&v.start),
                hs(&v.end),
                hs(&v.mid)
            ),
            Content::Sticker { base, camera_inset } => {
                format!("size={} camera={}", hs(base), u8::from(*camera_inset))
            }
            Content::Reaction { dark } => {
                format!("dark={} template={}", u8::from(*dark), u8::from(self.templates[&item.payload]))
            }
            Content::Location(look) | Content::Link { look, .. } | Content::Weather(look) => {
                format!("style={} color={}", BADGES[usize::from(look.style)], hc(look.color()))
            }
        };
        let kind = match item.content {
            Content::Text(_) => "text",
            Content::Sticker { .. } => "sticker",
            Content::Location(_) => "location",
            Content::Link { .. } => "link",
            Content::Reaction { .. } => "reaction",
            Content::Weather(_) => "weather",
            Content::Shape(_) => "shape",
            Content::Bubble(_) => "bubble",
            Content::Vector(_) => "vector",
        };
        format!(
            "element e{} kind={kind} pos={} scale={} rot={} mirror={} ref={} box={} {content}",
            item.id,
            hs(&item.position),
            h(item.scale),
            h(item.rotation),
            u8::from(item.mirrored),
            hs(&item.reference),
            hs(&item.size())
        )
    }

    fn name(&mut self, number: u64) -> String {
        let at = self.names.iter().position(|&n| n == number).unwrap_or_else(|| {
            self.names.push(number);
            self.names.len() - 1
        });
        format!("k{}", at + 1)
    }

    fn stroke_names(&mut self, touches: &[Touch]) -> String {
        let names = touches.iter().map(|touch| self.name(touch.number)).collect();
        list(names)
    }

    fn apply(&mut self, command: Command) -> Outcome {
        let out = self.session.step(command);
        match out.stroke {
            Some(StrokeEffect::Begin(stroke)) => self.draft = Some(Painted { stroke, points: vec![stroke.point] }),
            Some(StrokeEffect::Point(point)) => self.draft.as_mut().unwrap().points.push(point),
            Some(StrokeEffect::Commit) => {
                let draft = self.draft.take().unwrap();
                self.painted.insert(draft.stroke.number, draft);
            }
            Some(StrokeEffect::Drop) => self.draft = None,
            Some(StrokeEffect::Fill(stroke)) => {
                self.draft = None;
                self.painted.insert(stroke.number, Painted { stroke, points: vec![stroke.point] });
            }
            None => {}
        }
        out
    }

    fn stroke_number(&mut self) -> u64 {
        self.next_stroke += 1;
        self.next_stroke
    }

    fn state(&mut self, line: &str) -> Option<String> {
        let (word, rest) = line.split_once(' ').unwrap_or((line, ""));
        let editing = &self.session.editing;
        let frame = self.session.viewport.frame();
        Some(match word {
            "order" => format!("order {}", list(editing.entities.iter().map(|e| format!("e{}", e.id)).collect())),
            "strokes" => {
                let touches = editing.touches.clone();
                format!("strokes {}", self.stroke_names(&touches))
            }
            "selected" => format!("selected {}", editing.selected_id.map_or("-".into(), |id| format!("e{id}"))),
            "editing" => format!("editing {}", editing.editing_id().map_or("-".into(), |id| format!("e{id}"))),
            "history" => format!("history undo={} redo={}", editing.undo_steps().count(), editing.redo_steps().len()),
            "undotop" | "redotop" => {
                let top = if word == "undotop" { editing.undo_steps().last() } else { editing.redo_steps().last() };
                match top.cloned() {
                    None => format!("{word} -"),
                    Some(top) => format!(
                        "{word} strokes={} order={}",
                        self.stroke_names(&top.touches),
                        list(top.entities.iter().map(|e| format!("e{}", e.id)).collect())
                    ),
                }
            }
            "draft" => match &self.draft {
                None => "no draft".into(),
                Some(d) => format!(
                    "draft action={} canvas={} color={} width={} n={} last={}",
                    ACTIONS[usize::from(d.stroke.action)],
                    hs(&d.stroke.canvas),
                    fields(rest)["color"],
                    h(d.stroke.width),
                    d.points.len(),
                    hs(d.points.last().unwrap())
                ),
            },
            "stroke" => {
                let name = rest.split(' ').next().unwrap();
                let at: usize = name.trim_start_matches('k').parse().unwrap();
                let painted = &self.painted[&self.names[at - 1]];
                let s = painted.stroke;
                let recorded = color(fields(rest)["color"]);
                let shown = [s.color.red, s.color.green, s.color.blue, s.color.alpha];
                let near = shown.iter().zip([recorded.red, recorded.green, recorded.blue, recorded.alpha]);
                assert!(near.into_iter().all(|(a, b)| (a - b).abs() < 1e-6), "color of {name}: {shown:?} {recorded:?}");
                format!(
                    "stroke {name} action={} canvas={} color={} width={} points={}",
                    ACTIONS[usize::from(s.action)],
                    hs(&s.canvas),
                    fields(rest)["color"],
                    h(s.width),
                    painted.points.iter().map(|p| hs(p)).collect::<Vec<_>>().join(";")
                )
            }
            "view" => format!(
                "view zoom={} scale={} frame={},{}",
                h(self.session.viewport.zoom),
                h(self.session.viewport.scale()),
                hs(&frame.origin),
                hs(&frame.size)
            ),
            "snap" => format!(
                "snap x={} y={} guide={}",
                u8::from(self.session.snap_x),
                u8::from(self.session.snap_y),
                self.session.guide.map_or("-".into(), h)
            ),
            "handles" => match self.session.selection() {
                None => "handles -".into(),
                Some(selection) => {
                    let handles: Vec<String> = selection
                        .handles
                        .iter()
                        .map(|(handle, point)| {
                            let kind = match handle {
                                Handle::ScaleRotate => "scale".into(),
                                Handle::Resize(x, y) => format!("resize:{x}:{y}"),
                                Handle::Tail => "tail".into(),
                                Handle::VectorStart => "start".into(),
                                Handle::VectorEnd => "end".into(),
                                Handle::VectorMid => "mid".into(),
                            };
                            format!("{kind},{}", hs(point))
                        })
                        .collect();
                    format!("handles {}", handles.join(";"))
                }
            },
            "outline" => match self.session.selection().and_then(|s| s.outline) {
                None => "outline -".into(),
                Some(o) => format!(
                    "outline {},{},{}",
                    if o.ellipse { "ellipse" } else { "rounded" },
                    hs(&o.center),
                    hs(&o.size)
                ),
            },
            "tool" => format!(
                "tool {} color={} size={} drawColor={}",
                TOOLS[editing.tool() as usize],
                hc(editing.current_color()),
                editing.current_size().map_or("-".into(), h),
                hc(editing.drawing_color())
            ),
            "preview" => format!("preview {}", h(self.session.size_preview)),
            "can" => format!(
                "can undo={} redo={} clear={}",
                u8::from(editing.can_undo()),
                u8::from(editing.can_redo()),
                u8::from(editing.can_clear())
            ),
            _ => return None,
        })
    }

    fn all_toolstates(&self) -> String {
        let states = Tool::ALL.map(|tool| {
            let state = self.session.editing.settings().state(tool);
            format!("{},{}", h(state.size), hc(state.color))
        });
        format!("toolstates {}", states.join(";"))
    }
}

fn open(lines: &[&str]) -> (Replay, usize) {
    let head = fields(lines[0]);
    let mut replay = Replay {
        session: Session::new(Setup {
            view: [0.0; 2],
            image: [0.0; 2],
            settings: ToolSettings::default(),
            max_links: 0,
            max_reactions: 0,
            touches: Vec::new(),
            items: Vec::new(),
        }),
        elements: 0,
        payloads: 0,
        next_stroke: 0,
        names: Vec::new(),
        painted: HashMap::new(),
        draft: None,
        templates: HashMap::new(),
        printed: HashMap::new(),
        toolstates: String::new(),
    };
    let (mut touches, mut items) = (Vec::new(), Vec::new());
    let mut used = 1;
    for line in lines[1..].iter().take_while(|line| line.starts_with(">+ ")) {
        used += 1;
        let line = &line[3..];
        if let Some(rest) = line.strip_prefix("stroke ") {
            let f = fields(rest);
            let number_ = replay.stroke_number();
            let points: Vec<[f64; 2]> = f["points"].split(';').map(pair).collect();
            let action = index(&ACTIONS, f["action"]);
            let stroke = Stroke {
                number: number_,
                action,
                point: points[0],
                canvas: pair(f["canvas"]),
                width: number(f["width"]),
                color: color(f["color"]),
            };
            replay.painted.insert(number_, Painted { stroke, points });
            let at: usize = rest.split(' ').next().unwrap().trim_start_matches('k').parse().unwrap();
            replay.names.resize(at - 1, 0);
            replay.names.push(number_);
            touches.push(Touch { number: number_, action });
        } else {
            let item = replay.element(line);
            replay.elements = replay.elements.max(item.id);
            items.push(item);
        }
    }
    let limit = |name: &str| head.get(name).map_or(0, |value| value.parse().unwrap());
    replay.session = Session::new(Setup {
        view: pair(head["view"]),
        image: pair(head["image"]),
        settings: ToolSettings::new(Tool::ALL[usize::from(index(&TOOLS, head["tool"]))]),
        max_links: if head.contains_key("links") { limit("links") } else { 3 },
        max_reactions: if head.contains_key("reactions") { limit("reactions") } else { 1 },
        touches,
        items,
    });
    (replay, used)
}

fn measured(after: &[&str], replay: &Replay, id: i64) -> [f64; 2] {
    let head = format!("element e{id} ");
    after
        .iter()
        .take_while(|line| !line.starts_with('>'))
        .find(|line| line.starts_with(&head))
        .map(|line| pair(fields(line)["box"]))
        .or_else(|| replay.session.editing.entity(id).map(|item| item.measured))
        .unwrap_or([0.0, 0.0])
}

fn event(replay: &mut Replay, line: &str, after: &[&str]) {
    let (word, rest) = line.split_once(' ').unwrap_or((line, ""));
    let f = fields(rest);
    let words: Vec<&str> = rest.split(' ').collect();
    let flag = |name: &str| f[name] == "1";
    let command = match word {
        "press" => Command::Down {
            point: pair(words[0]),
            clicks: f["clicks"].parse().unwrap(),
            number: replay.stroke_number(),
        },
        "drag" => Command::Drag { point: pair(words[0]) },
        "release" => Command::Up,
        "fill" => Command::Hold { number: replay.stroke_number() },
        "secondary" => Command::Menu { point: pair(words[0]) },
        "pinch" => Command::Pinch { magnification: number(words[0]), point: pair(words[1]), ended: flag("ended") },
        "twist" => Command::Twist { degrees: number(words[0]), ended: flag("ended") },
        "scroll" => {
            let [dx, dy] = pair(words[0]);
            Command::Pan { dx, dy }
        }
        "zoomOut" => Command::ZoomOut,
        "resize" => Command::Resize { view: pair(words[0]) },
        "tool" => Command::Tool {
            tool: (words[0] != "-").then(|| Tool::ALL[usize::from(index(&TOOLS, words[0]))]),
        },
        "size" => Command::Size { value: number(words[0]), last: flag("final") },
        "previewSize" => Command::PreviewSize { value: (words[0] != "-").then(|| number(words[0])) },
        "color" => Command::Color { color: color(words[0]), last: flag("final") },
        "colorPicker" => Command::EndContinuous,
        "undo" => Command::Undo,
        "redo" => Command::Redo,
        "delete" => Command::DeleteSelected,
        "clear" => Command::Clear,
        "flip" => Command::FlipSelected,
        "deselect" => Command::Deselect,
        "addText" => {
            replay.elements += 1;
            Command::AddText { id: replay.elements }
        }
        "type" => {
            let id = replay.session.editing.editing_id().unwrap_or(0);
            Command::Typed { string: text(words[0]), measured: measured(after, replay, id) }
        }
        "endText" => Command::FinishText { commit: flag("commit") },
        "addShape" => {
            replay.elements += 1;
            Command::AddShape {
                id: replay.elements,
                kind: index(&SHAPES, f["kind"]),
                size: [number(f["width"]), number(f["height"])],
                line_width: number(f["lineWidth"]),
                tail: [number(f["tailX"]), number(f["tailY"])],
                half: number(f["half"]),
            }
        }
        "addSticker" => {
            replay.elements += 1;
            replay.payloads += 1;
            Command::AddSticker { id: replay.elements, payload: replay.payloads, image: pair(f["picture"]), point: None }
        }
        "drawType" => Command::DrawType { draw: index(&["fill", "stroke"], words[0]) },
        "vectorType" => {
            Command::VectorType { kind: index(&["oneSidedArrow", "twoSidedArrow", "line"], words[0]) }
        }
        "textStyle" => Command::TextStyle { style: index(&["regular", "filled", "semi"], words[0]) },
        "textAlignment" => Command::TextAlignment { alignment: index(&["left", "center", "right"], words[0]) },
        "textFont" => Command::TextFont { font: words[0].parse().unwrap() },
        "action" => {
            let id: i64 = words[0].trim_start_matches('e').parse().unwrap();
            match words[1] {
                "delete" => Command::Delete { id },
                "flip" => Command::Flip { id },
                "moveForward" => Command::Front { id },
                "edit" => Command::EditText { id },
                "changeStyle" => Command::NextStyle { id },
                "duplicate" => {
                    let new = replay.elements + 1;
                    let before = replay.session.editing.entities.len();
                    replay.apply(Command::Duplicate { id, new });
                    if replay.session.editing.entities.len() > before {
                        replay.elements = new;
                    }
                    return;
                }
                other => panic!("action {other}"),
            }
        }
        "done" => Command::FinishText { commit: true },
        "cancel" => Command::PrepareCancel,
        "finishCancel" => return,
        other => panic!("event {other}"),
    };
    let out = replay.apply(command);
    if let Some(Ask::Measure(id)) = out.ask {
        let size = measured(after, replay, id);
        replay.apply(Command::Measured { id, size });
    }
    if word == "cancel" {
        let changed = after.iter().find_map(|line| line.strip_prefix("cansave ")).expect("cansave");
        assert_eq!(u8::from(out.flags & telegram_canvas_editing::flag::HAS_CHANGES != 0).to_string(), changed);
    }
}

fn replay(name: &str, script: &str) -> usize {
    let lines: Vec<&str> = script.lines().collect();
    let mut current: Option<Replay> = None;
    let mut at = 0;
    let mut checked = 0;
    let mut last_event = "";
    while at < lines.len() {
        let line = lines[at];
        if line.starts_with(">> open") || line.starts_with("> open") {
            let (mut opened, used) = open(&lines[at..]);
            if let Some(old) = current.take() {
                opened.next_stroke = opened.next_stroke.max(old.next_stroke);
                opened.toolstates = old.toolstates;
            }
            current = Some(opened);
            at += used;
            last_event = line;
            continue;
        }
        at += 1;
        let Some(replay) = current.as_mut() else { panic!("{name}: {line}") };
        if let Some(input) = line.strip_prefix("> ") {
            last_event = line;
            if !input.starts_with("turn ") {
                event(replay, input, &lines[at..]);
            }
            continue;
        }
        let context = || format!("{name} line {at} after `{last_event}`");
        if line.starts_with("element ") {
            let id: i64 = line.split(' ').nth(1).unwrap().trim_start_matches('e').parse().unwrap();
            replay.printed.insert(id, line.trim_end().to_owned());
            continue;
        }
        if line.starts_with("toolstates ") {
            replay.toolstates = line.to_owned();
            continue;
        }
        if let Some(actual) = replay.state(line) {
            assert_eq!(actual.trim_end(), line.trim_end(), "{}", context());
            checked += 1;
        }
        if line.starts_with("can ") {
            for item in replay.session.editing.entities.iter() {
                let expected = replay.printed.get(&item.id).map(String::as_str).unwrap_or("");
                assert_eq!(replay.line(item).trim_end(), expected, "{}", context());
                checked += 1;
            }
            assert_eq!(replay.all_toolstates(), replay.toolstates, "{}", context());
        }
    }
    checked
}

#[test]
fn the_canvas_does_what_the_swift_one_recorded() {
    let folder = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/scripts");
    let mut paths: Vec<_> = std::fs::read_dir(folder).expect("the scripts").map(|entry| entry.unwrap().path()).collect();
    paths.sort();
    assert!(paths.len() >= 6, "{} scripts", paths.len());
    let mut failures = Vec::new();
    for path in paths {
        let name = path.file_name().unwrap().to_string_lossy().into_owned();
        let script = std::fs::read_to_string(&path).unwrap();
        if std::panic::catch_unwind(|| replay(&name, &script)).is_err() {
            failures.push(name);
        }
    }
    assert!(failures.is_empty(), "{failures:?}");
}
