use std::sync::Mutex;
use telegram_widget_render_wire::{
    ClientFrame, ClientFrames, DiagGate, Geometry, Header, HeldSizesWindow, InboundRate, Input, InputTrust, Kind,
    MAX_MENU_ITEMS, MAX_MENU_TITLE_BYTES, MAX_MENU_WIRE_BYTES, MAX_SURFACES, MAX_SURFACE_TOKEN_BYTES, MainBudgetState,
    Rect, Request, Resize, ServiceFrame, StageLayout, StartupGate, SurfaceBudgetState, Verdict, acceptable_dimensions,
    acceptable_surface, acceptable_surface_descriptor, accepts_size, accepts_viewport, admit_surface,
    admitted_message_cost, allows_inbound_message, bounded_text_window, clean_menu_title, encode_decode_header,
    encode_page_header, menu_accepts, menu_presentation_rect, menu_reply, open_reply_header, pixel_size,
    plan_input_dispatch, snapshot_rows, stage_canvas_height, valid_color_matrix, valid_page_reply_header,
    valid_payload_length, valid_selection_color,
};

static SURFACE_BUDGET: Mutex<SurfaceBudgetState> = Mutex::new(SurfaceBudgetState::new());

#[repr(u8)]
enum RuleOp {
    PayloadHeader = 1,
    MenuCleanTitle = 2,
    AcceptableSurface = 3,
    AcceptableDimensions = 4,
    PixelSize = 5,
    FrameGeometry = 6,
    SnapshotRows = 7,
    ClientFramesReset = 8,
    ClientFramesRegister = 9,
    ClientFramesAccept = 10,
    EncodeInput = 11,
    DecodeInput = 12,
    EncodeDecodePayload = 13,
    EncodeReplyPage = 14,
    ValidateReplyPage = 15,
    DecodeServiceChannel = 16,
    DecodeClientChannel = 17,
    DecodeOpenReply = 18,
    DecodeMenuReply = 19,
    InboundRateAllows = 20,
    MainBudgetTake = 21,
    MainBudgetGive = 22,
    DiagGateAdmit = 23,
    DiagGateFinish = 24,
    InboundMessageAllows = 25,
    InboundMessageCost = 26,
    BoundedTextLen = 27,
    MenuBound = 28,
    MenuAccepts = 29,
    InputTrustStep = 30,
    InputTrustAllowsMenu = 31,
    InputTrustAdmit = 32,
    BoundSurface = 33,
    BoundResizeDiff = 34,
    StartupGateReceive = 35,
    StageCanvasHeight = 36,
    StageLayoutInit = 37,
    StageLayoutResize = 38,
    StageLayoutViewport = 39,
    AcceptsSize = 40,
    AcceptsViewport = 41,
    AcceptableSurfaceDescriptor = 42,
    SurfaceBudgetTake = 43,
    SurfaceBudgetGive = 44,
    ValidColorMatrix = 45,
    ValidSelectionColor = 46,
    HeldSizesHold = 47,
    HeldSizesRelease = 48,
    PlanInputDispatch = 49,
}

impl RuleOp {
    fn parse(id: u64) -> Option<Self> {
        match id {
            1 => Some(Self::PayloadHeader),
            2 => Some(Self::MenuCleanTitle),
            3 => Some(Self::AcceptableSurface),
            4 => Some(Self::AcceptableDimensions),
            5 => Some(Self::PixelSize),
            6 => Some(Self::FrameGeometry),
            7 => Some(Self::SnapshotRows),
            8 => Some(Self::ClientFramesReset),
            9 => Some(Self::ClientFramesRegister),
            10 => Some(Self::ClientFramesAccept),
            11 => Some(Self::EncodeInput),
            12 => Some(Self::DecodeInput),
            13 => Some(Self::EncodeDecodePayload),
            14 => Some(Self::EncodeReplyPage),
            15 => Some(Self::ValidateReplyPage),
            16 => Some(Self::DecodeServiceChannel),
            17 => Some(Self::DecodeClientChannel),
            18 => Some(Self::DecodeOpenReply),
            19 => Some(Self::DecodeMenuReply),
            20 => Some(Self::InboundRateAllows),
            21 => Some(Self::MainBudgetTake),
            22 => Some(Self::MainBudgetGive),
            23 => Some(Self::DiagGateAdmit),
            24 => Some(Self::DiagGateFinish),
            25 => Some(Self::InboundMessageAllows),
            26 => Some(Self::InboundMessageCost),
            27 => Some(Self::BoundedTextLen),
            28 => Some(Self::MenuBound),
            29 => Some(Self::MenuAccepts),
            30 => Some(Self::InputTrustStep),
            31 => Some(Self::InputTrustAllowsMenu),
            32 => Some(Self::InputTrustAdmit),
            33 => Some(Self::BoundSurface),
            34 => Some(Self::BoundResizeDiff),
            35 => Some(Self::StartupGateReceive),
            36 => Some(Self::StageCanvasHeight),
            37 => Some(Self::StageLayoutInit),
            38 => Some(Self::StageLayoutResize),
            39 => Some(Self::StageLayoutViewport),
            40 => Some(Self::AcceptsSize),
            41 => Some(Self::AcceptsViewport),
            42 => Some(Self::AcceptableSurfaceDescriptor),
            43 => Some(Self::SurfaceBudgetTake),
            44 => Some(Self::SurfaceBudgetGive),
            45 => Some(Self::ValidColorMatrix),
            46 => Some(Self::ValidSelectionColor),
            47 => Some(Self::HeldSizesHold),
            48 => Some(Self::HeldSizesRelease),
            49 => Some(Self::PlanInputDispatch),
            _ => None,
        }
    }
}

struct BufReader<'a> {
    data: &'a [u8],
    pos: usize,
}

impl<'a> BufReader<'a> {
    fn new(data: &'a [u8]) -> Self {
        Self { data, pos: 0 }
    }

    fn take<const N: usize>(&mut self) -> Option<[u8; N]> {
        let slice = self.data.get(self.pos..self.pos + N)?;
        self.pos += N;
        slice.try_into().ok()
    }

    fn u8(&mut self) -> Option<u8> {
        Some(self.take::<1>()?[0])
    }

    fn u16(&mut self) -> Option<u16> {
        Some(u16::from_le_bytes(self.take()?))
    }

    fn u32(&mut self) -> Option<u32> {
        Some(u32::from_le_bytes(self.take()?))
    }

    fn i64(&mut self) -> Option<i64> {
        Some(i64::from_le_bytes(self.take()?))
    }

    fn u64(&mut self) -> Option<u64> {
        Some(u64::from_le_bytes(self.take()?))
    }

    fn f64(&mut self) -> Option<f64> {
        Some(f64::from_le_bytes(self.take()?))
    }

    fn slice(&mut self, len: usize) -> Option<&'a [u8]> {
        let end = self.pos.checked_add(len)?;
        let slice = self.data.get(self.pos..end)?;
        self.pos = end;
        Some(slice)
    }

    fn rest(&self) -> &'a [u8] {
        &self.data[self.pos..]
    }

    fn done(&self) -> bool {
        self.pos == self.data.len()
    }
}

struct BufWriter<'a> {
    data: &'a mut [u8],
    pos: usize,
}

impl<'a> BufWriter<'a> {
    fn new(data: &'a mut [u8]) -> Self {
        Self { data, pos: 0 }
    }

    fn bytes(&mut self, src: &[u8]) -> Option<()> {
        let dst = self.data.get_mut(self.pos..self.pos + src.len())?;
        dst.copy_from_slice(src);
        self.pos += src.len();
        Some(())
    }

    fn zeros(&mut self, len: usize) -> Option<()> {
        let end = self.pos.checked_add(len)?;
        let dst = self.data.get_mut(self.pos..end)?;
        dst.fill(0);
        self.pos = end;
        Some(())
    }

    fn u8(&mut self, v: u8) -> Option<()> {
        self.bytes(&[v])
    }

    fn i32(&mut self, v: i32) -> Option<()> {
        self.bytes(&v.to_le_bytes())
    }

    fn u32(&mut self, v: u32) -> Option<()> {
        self.bytes(&v.to_le_bytes())
    }

    fn i64(&mut self, v: i64) -> Option<()> {
        self.bytes(&v.to_le_bytes())
    }

    fn u64(&mut self, v: u64) -> Option<()> {
        self.bytes(&v.to_le_bytes())
    }

    fn f64(&mut self, v: f64) -> Option<()> {
        self.bytes(&v.to_le_bytes())
    }

    fn done(&self) -> bool {
        self.pos == self.data.len()
    }
}

fn kind_from_tag(tag: u8) -> Option<Kind> {
    match tag {
        1 => Some(Kind::Down),
        2 => Some(Kind::Drag),
        3 => Some(Kind::Up),
        4 => Some(Kind::Move),
        5 => Some(Kind::Exit),
        6 => Some(Kind::Scroll),
        _ => None,
    }
}

fn read_client_frames(r: &mut BufReader<'_>) -> Option<ClientFrames> {
    let slots = [
        (r.i64()?, r.i64()?),
        (r.i64()?, r.i64()?),
        (r.i64()?, r.i64()?),
        (r.i64()?, r.i64()?),
    ];
    let last = r.i64()?;
    Some(ClientFrames::from_raw(slots, last, -1))
}

fn write_client_frames(w: &mut BufWriter<'_>, frames: &ClientFrames) -> Option<()> {
    let (slots, last, _) = frames.to_raw();
    for (sw, sh) in slots {
        w.i64(sw)?;
        w.i64(sh)?;
    }
    w.i64(last)
}

fn write_geometry(w: &mut BufWriter<'_>, g: Geometry) -> Option<()> {
    w.f64(g.scale)?;
    w.f64(g.top)?;
    w.f64(g.height)?;
    w.f64(g.shown[0])?;
    w.f64(g.shown[1])?;
    w.f64(g.surface[0])?;
    w.f64(g.surface[1])
}

fn read_input_trust(r: &mut BufReader<'_>) -> Option<InputTrust> {
    InputTrust::from_raw(r.f64()?, r.f64()?, r.f64()?, r.f64()?, r.u8()?, r.u8()?, r.u8()?)
}

fn write_input_trust(w: &mut BufWriter<'_>, trust: &InputTrust) -> Option<()> {
    let (input, last_press, grant, press_time, has_press, position, gestured) = trust.to_raw();
    w.f64(input)?;
    w.f64(last_press)?;
    w.f64(grant)?;
    w.f64(press_time)?;
    w.u8(has_press)?;
    w.u8(position)?;
    w.u8(gestured)
}

fn write_cleaned_title(w: &mut BufWriter<'_>, raw: &[u8]) -> Option<()> {
    let text = std::str::from_utf8(raw).ok()?;
    let slot = raw.len().min(MAX_MENU_TITLE_BYTES);
    let cleaned = clean_menu_title(text);
    if cleaned.len() > slot {
        return None;
    }
    w.u32(u32::try_from(cleaned.len()).ok()?)?;
    w.bytes(cleaned.as_bytes())?;
    w.zeros(slot - cleaned.len())
}

fn read_stage_layout(r: &mut BufReader<'_>) -> Option<StageLayout> {
    StageLayout::from_raw(r.f64()?, r.f64()?, r.f64()?, r.f64()?, r.f64()?, r.f64()?, r.f64()?, r.f64()?, r.u8()?)
}

fn write_stage_layout(w: &mut BufWriter<'_>, layout: &StageLayout) -> Option<()> {
    let (values, has_vp) = layout.to_raw();
    for v in values {
        w.f64(v)?;
    }
    w.u8(has_vp)
}

fn read_surface_descriptor(r: &mut BufReader<'_>) -> Option<(u32, usize, usize, usize, usize, usize, usize)> {
    let (fmt, bpe, planes, width, height, stride, alloc) =
        (r.u64()?, r.i64()?, r.i64()?, r.i64()?, r.i64()?, r.i64()?, r.i64()?);
    if !r.done() {
        return None;
    }
    let fmt = u32::try_from(fmt).ok()?;
    let bpe = usize::try_from(bpe).ok()?;
    let planes = usize::try_from(planes).ok()?;
    let width = usize::try_from(width).ok()?;
    let height = usize::try_from(height).ok()?;
    let stride = usize::try_from(stride).ok()?;
    let alloc = usize::try_from(alloc).ok()?;
    Some((fmt, bpe, planes, width, height, stride, alloc))
}

fn dispatch_rule(id: u64, input: &[u8], output: &mut [u8]) -> Option<bool> {
    let op = RuleOp::parse(id)?;
    let mut r = BufReader::new(input);
    let mut w = BufWriter::new(output);
    match op {
        RuleOp::PayloadHeader => {
            let body_count = r.u64()?;
            let flag = r.u8()?;
            let size = u32::from_be_bytes(r.take()?) as usize;
            if !r.done() || !w.done() {
                return None;
            }
            Some(flag <= 1 && valid_payload_length(size) && body_count == 5 + size as u64)
        }
        RuleOp::MenuCleanTitle => {
            if input.len() > MAX_MENU_WIRE_BYTES {
                return None;
            }
            write_cleaned_title(&mut w, input)?;
            Some(w.done())
        }
        RuleOp::AcceptableSurface => {
            let (width, height, stride, alloc) = (r.i64()?, r.i64()?, r.i64()?, r.i64()?);
            if !r.done() || !w.done() {
                return None;
            }
            let (Ok(width), Ok(height), Ok(stride), Ok(alloc)) =
                (usize::try_from(width), usize::try_from(height), usize::try_from(stride), usize::try_from(alloc))
            else {
                return Some(false);
            };
            Some(acceptable_surface(width, height, stride, alloc))
        }
        RuleOp::AcceptableDimensions => {
            let (width, height) = (r.i64()?, r.i64()?);
            if !r.done() || !w.done() {
                return None;
            }
            let (Ok(width), Ok(height)) = (usize::try_from(width), usize::try_from(height)) else {
                return Some(false);
            };
            Some(acceptable_dimensions(width, height))
        }
        RuleOp::PixelSize => {
            let (width, height, scale) = (r.f64()?, r.f64()?, r.f64()?);
            if !r.done() || w.data.len() != 16 {
                return None;
            }
            let (pw, ph) = pixel_size(width, height, scale)?;
            w.i64(pw as i64)?;
            w.i64(ph as i64)?;
            Some(w.done())
        }
        RuleOp::FrameGeometry => {
            let (width, height, top, pw, ph) = (r.f64()?, r.f64()?, r.f64()?, r.i64()?, r.i64()?);
            if !r.done() || w.data.len() != 56 {
                return None;
            }
            let g = Geometry::compute(width, height, top, pw, ph)?;
            write_geometry(&mut w, g)?;
            Some(w.done())
        }
        RuleOp::SnapshotRows => {
            let (aw, ah, bpr) = (r.i64()?, r.i64()?, r.i64()?);
            let (sw, sh, top, height, scale) = (r.f64()?, r.f64()?, r.f64()?, r.f64()?, r.f64()?);
            if !r.done() || w.data.len() != 8 {
                return None;
            }
            let rows = snapshot_rows(aw, ah, bpr, sw, sh, top, height, scale)?;
            w.i64(rows)?;
            Some(w.done())
        }
        RuleOp::ClientFramesReset => {
            let mut frames = read_client_frames(&mut r)?;
            if !r.done() || w.data.len() != 72 {
                return None;
            }
            frames.reset();
            write_client_frames(&mut w, &frames)?;
            Some(w.done())
        }
        RuleOp::ClientFramesRegister => {
            let mut frames = read_client_frames(&mut r)?;
            let (slot, pw, ph, stride, alloc) = (r.i64()?, r.i64()?, r.i64()?, r.i64()?, r.i64()?);
            if !r.done() || w.data.len() != 72 {
                return None;
            }
            let (Ok(slot), Ok(pw), Ok(ph), Ok(stride), Ok(alloc)) = (
                usize::try_from(slot),
                usize::try_from(pw),
                usize::try_from(ph),
                usize::try_from(stride),
                usize::try_from(alloc),
            ) else {
                return Some(false);
            };
            if !frames.register(slot, pw, ph, stride, alloc) {
                return Some(false);
            }
            write_client_frames(&mut w, &frames)?;
            Some(w.done())
        }
        RuleOp::ClientFramesAccept => {
            let mut frames = read_client_frames(&mut r)?;
            let (number, slot, width, height, top, sizes) =
                (r.i64()?, r.i64()?, r.f64()?, r.f64()?, r.f64()?, r.i64()?);
            if !r.done() || w.data.len() != 128 {
                return None;
            }
            let Ok(slot) = usize::try_from(slot) else {
                return Some(false);
            };
            let g = frames.accept(number, slot, width, height, top, sizes)?;
            write_client_frames(&mut w, &frames)?;
            write_geometry(&mut w, g)?;
            Some(w.done())
        }
        RuleOp::EncodeInput => {
            let kind = kind_from_tag(r.u8()?)?;
            let precise_raw = r.u8()?;
            if precise_raw > 1 {
                return Some(false);
            }
            let (x, y) = (r.f64()?, r.f64()?);
            let clicks_raw = r.i64()?;
            let modifiers = r.u64()?;
            let (dx, dy) = (r.f64()?, r.f64()?);
            let (phase, momentum) = (r.u64()?, r.u64()?);
            if !r.done() || w.data.len() != 62 {
                return None;
            }
            let Ok(clicks) = i32::try_from(clicks_raw) else {
                return Some(false);
            };
            let Ok((_, body)) = Request::Input(Input {
                kind,
                precise: precise_raw != 0,
                x,
                y,
                clicks,
                modifiers,
                dx,
                dy,
                phase,
                momentum,
            })
            .encode() else {
                return Some(false);
            };
            w.bytes(&body)?;
            Some(w.done())
        }
        RuleOp::DecodeInput => {
            if w.data.len() != 66 {
                return None;
            }
            let Ok(Request::Input(i)) = Request::decode(4, input) else {
                return Some(false);
            };
            w.u8(i.kind as u8)?;
            w.u8(u8::from(i.precise))?;
            w.f64(i.x)?;
            w.f64(i.y)?;
            w.i64(i64::from(i.clicks))?;
            w.u64(i.modifiers)?;
            w.f64(i.dx)?;
            w.f64(i.dy)?;
            w.u64(i.phase)?;
            w.u64(i.momentum)?;
            Some(w.done())
        }
        RuleOp::EncodeDecodePayload => {
            let flag = r.u8()?;
            let len = r.u64()?;
            if !r.done() || flag > 1 || w.data.len() != 5 {
                return None;
            }
            let Ok(len) = usize::try_from(len) else {
                return Some(false);
            };
            let Ok(header) = encode_decode_header(flag != 0, len) else {
                return Some(false);
            };
            w.bytes(&header)?;
            Some(w.done())
        }
        RuleOp::EncodeReplyPage => {
            let len = r.u64()?;
            if !r.done() || w.data.len() != 4 {
                return None;
            }
            let Ok(len) = usize::try_from(len) else {
                return Some(false);
            };
            let Ok(header) = encode_page_header(len) else {
                return Some(false);
            };
            w.bytes(&header)?;
            Some(w.done())
        }
        RuleOp::ValidateReplyPage => {
            let body_len = r.u64()?;
            let head: [u8; 4] = r.take()?;
            if !r.done() || !w.done() {
                return None;
            }
            let Ok(body_len) = usize::try_from(body_len) else {
                return Some(false);
            };
            Some(valid_page_reply_header(body_len, head))
        }
        RuleOp::DecodeServiceChannel => {
            let kind = r.u16()?;
            let reply_raw = r.u8()?;
            if reply_raw > 1 {
                return Some(false);
            }
            let files = usize::try_from(r.u32()?).ok()?;
            let surfaces = usize::try_from(r.u32()?).ok()?;
            let Ok(body_len) = usize::try_from(r.u64()?) else {
                return Some(false);
            };
            let header = Header { kind, reply: reply_raw != 0, files, surfaces, frame_surface: false };
            let Ok(msg) = ServiceFrame::decode(header, body_len, r.rest()) else {
                return Some(false);
            };
            match msg {
                ServiceFrame::Open { theme_len, width, scale, settings_len } => {
                    w.u32(u32::try_from(theme_len).ok()?)?;
                    w.u32(u32::try_from(settings_len).ok()?)?;
                    w.f64(width)?;
                    w.f64(scale)?;
                }
                ServiceFrame::Prewarm(a, b) | ServiceFrame::Viewport(a, b) => {
                    w.f64(a)?;
                    w.f64(b)?;
                }
                ServiceFrame::Send(n) | ServiceFrame::Theme(n) | ServiceFrame::Update(n) | ServiceFrame::Input(n) => {
                    w.u32(u32::try_from(n).ok()?)?;
                }
                ServiceFrame::Visible(v) => {
                    w.u8(u8::from(v))?;
                }
                ServiceFrame::Size(width, height, scale) => {
                    w.f64(width)?;
                    w.f64(height)?;
                    w.f64(scale)?;
                }
                ServiceFrame::Shown(frame) => {
                    w.i64(frame)?;
                }
                ServiceFrame::Load | ServiceFrame::Ask | ServiceFrame::Destroy => {}
            }
            Some(w.done())
        }
        RuleOp::DecodeClientChannel => {
            let kind = r.u16()?;
            let reply_raw = r.u8()?;
            let files = usize::try_from(r.u32()?).ok()?;
            let surfaces = usize::try_from(r.u32()?).ok()?;
            let frame_raw = r.u8()?;
            if reply_raw > 1 || frame_raw > 1 {
                return Some(false);
            }
            let Ok(body_len) = usize::try_from(r.u64()?) else {
                return Some(false);
            };
            let header = Header {
                kind,
                reply: reply_raw != 0,
                files,
                surfaces,
                frame_surface: frame_raw != 0,
            };
            let Ok(msg) = ClientFrame::decode(header, body_len, r.rest()) else {
                return Some(false);
            };
            match msg {
                ClientFrame::Prepared(source_bytes, len) => {
                    w.i64(source_bytes)?;
                    w.u32(u32::try_from(len).ok()?)?;
                }
                ClientFrame::Diagnostic(a, b) => {
                    w.u32(u32::try_from(a).ok()?)?;
                    w.u32(u32::try_from(b).ok()?)?;
                }
                ClientFrame::Surface(slot) => {
                    w.i32(slot)?;
                }
                ClientFrame::Frame { number, slot, width, height, top, sizes } => {
                    w.i64(number)?;
                    w.i32(slot)?;
                    w.f64(width)?;
                    w.f64(height)?;
                    w.f64(top)?;
                    w.i64(sizes)?;
                }
                ClientFrame::State(n) | ClientFrame::Surfaces(n) => {
                    w.u32(u32::try_from(n).ok()?)?;
                }
                ClientFrame::Reset | ClientFrame::Menu => {}
            }
            Some(w.done())
        }
        RuleOp::DecodeOpenReply => {
            let Ok(body_len) = usize::try_from(r.u64()?) else {
                return Some(false);
            };
            if w.data.len() != 5 {
                return None;
            }
            let Ok(error) = open_reply_header(body_len, r.rest()) else {
                return Some(false);
            };
            match error {
                Some(len) => {
                    w.u8(1)?;
                    w.u32(u32::try_from(len).ok()?)?;
                }
                None => {
                    w.u8(0)?;
                    w.u32(0)?;
                }
            }
            Some(w.done())
        }
        RuleOp::DecodeMenuReply => {
            if w.data.len() != 4 {
                return None;
            }
            let Ok(choice) = menu_reply(input) else {
                return Some(false);
            };
            w.i32(choice)?;
            Some(w.done())
        }
        RuleOp::InboundRateAllows => {
            let mut rate = InboundRate::from_raw(r.i64()?, r.i64()?, r.f64()?, r.u64()?, r.u64()?)?;
            let size = r.i64()?;
            let now = r.f64()?;
            if !r.done() || w.data.len() != 41 {
                return None;
            }
            let Ok(size) = usize::try_from(size) else {
                return Some(false);
            };
            let allowed = rate.allows(size, now);
            let (max_m, max_b, start, messages, bytes) = rate.to_raw();
            w.i64(max_m)?;
            w.i64(max_b)?;
            w.f64(start)?;
            w.u64(messages)?;
            w.u64(bytes)?;
            w.u8(u8::from(allowed))?;
            Some(w.done())
        }
        RuleOp::MainBudgetTake | RuleOp::MainBudgetGive => {
            let mut budget = MainBudgetState::from_raw(r.i64()?, r.i64()?, r.u8()?)?;
            let size = r.i64()?;
            if !r.done() || w.data.len() != 18 {
                return None;
            }
            let ok = match usize::try_from(size) {
                Ok(size) if matches!(op, RuleOp::MainBudgetTake) => budget.take(size),
                Ok(size) => budget.give(size),
                Err(_) => {
                    budget.trip();
                    false
                }
            };
            let (blocks, bytes, tripped) = budget.to_raw();
            w.i64(blocks)?;
            w.i64(bytes)?;
            w.u8(tripped)?;
            w.u8(u8::from(ok))?;
            Some(w.done())
        }
        RuleOp::DiagGateAdmit => {
            let mut gate = DiagGate::from_raw(r.f64()?, r.u64()?, r.u64()?)?;
            let now = r.f64()?;
            if !r.done() || w.data.len() != 25 {
                return None;
            }
            let allowed = gate.admit(now);
            let (start, messages, pending) = gate.to_raw();
            w.f64(start)?;
            w.u64(messages)?;
            w.u64(pending)?;
            w.u8(u8::from(allowed))?;
            Some(w.done())
        }
        RuleOp::DiagGateFinish => {
            let mut gate = DiagGate::from_raw(r.f64()?, r.u64()?, r.u64()?)?;
            if !r.done() || w.data.len() != 24 {
                return None;
            }
            if !gate.finish() {
                return Some(false);
            }
            let (start, messages, pending) = gate.to_raw();
            w.f64(start)?;
            w.u64(messages)?;
            w.u64(pending)?;
            Some(w.done())
        }
        RuleOp::InboundMessageAllows => {
            let size = r.i64()?;
            let is_input = r.u8()?;
            let kind = r.rest();
            if is_input > 1 || kind.len() > 16 || !w.done() {
                return None;
            }
            let Ok(size) = usize::try_from(size) else {
                return Some(false);
            };
            Some(allows_inbound_message(kind, is_input != 0, size))
        }
        RuleOp::InboundMessageCost => {
            let (src, payload, nodes, min_src) = (r.i64()?, r.i64()?, r.i64()?, r.i64()?);
            if !r.done() || w.data.len() != 8 {
                return None;
            }
            let (Ok(src), Ok(payload), Ok(nodes), Ok(min_src)) =
                (usize::try_from(src), usize::try_from(payload), usize::try_from(nodes), usize::try_from(min_src))
            else {
                return Some(false);
            };
            let cost = admitted_message_cost(src, payload, nodes, min_src)?;
            w.i64(i64::try_from(cost).ok()?)?;
            Some(w.done())
        }
        RuleOp::BoundedTextLen => {
            let (limit, start) = (r.i64()?, r.i64()?);
            if w.data.len() != 8 {
                return None;
            }
            let len = bounded_text_window(limit, start, r.rest())?;
            w.i64(i64::try_from(len).ok()?)?;
            Some(w.done())
        }
        RuleOp::MenuBound => {
            let (host_w, host_h, x, top, width, height) =
                (r.f64()?, r.f64()?, r.f64()?, r.f64()?, r.f64()?, r.f64()?);
            let count = r.i64()?;
            let flipped = r.u8()?;
            if !r.done() || flipped > 1 || w.data.len() != 40 {
                return None;
            }
            let Ok(count) = usize::try_from(count) else {
                return Some(false);
            };
            if !(1..=MAX_MENU_ITEMS).contains(&count) {
                return Some(false);
            }
            let (rect, anchor_y) =
                menu_presentation_rect(Rect { x, y: top, width, height }, host_w, host_h, flipped != 0)?;
            w.f64(rect.x)?;
            w.f64(rect.y)?;
            w.f64(rect.width)?;
            w.f64(rect.height)?;
            w.f64(anchor_y)?;
            Some(w.done())
        }
        RuleOp::MenuAccepts => {
            let choice = r.i64()?;
            if !w.done() {
                return None;
            }
            Some(menu_accepts(choice, r.rest()))
        }
        RuleOp::InputTrustStep => {
            let mut trust = read_input_trust(&mut r)?;
            let action = r.u64()?;
            let now = r.f64()?;
            if !r.done() || w.data.len() != 35 {
                return None;
            }
            match action {
                1..=6 => trust.receive(kind_from_tag(action as u8)?, now),
                7 => trust.keys(now),
                8 => trust.grant_menu(now),
                9 => trust.revoke_menu(),
                _ => return None,
            }
            write_input_trust(&mut w, &trust)?;
            Some(w.done())
        }
        RuleOp::InputTrustAllowsMenu => {
            let trust = read_input_trust(&mut r)?;
            let now = r.f64()?;
            if !r.done() || !w.done() {
                return None;
            }
            Some(trust.allows_menu(now))
        }
        RuleOp::InputTrustAdmit => {
            let mut trust = read_input_trust(&mut r)?;
            let trusted = r.u8()?;
            let now = r.f64()?;
            let kind_len = usize::from(r.u8()?);
            if trusted > 1 || kind_len > 16 {
                return None;
            }
            let kind_raw = r.slice(kind_len)?;
            let event_raw = r.rest();
            if event_raw.len() > 16 || w.data.len() != 36 {
                return None;
            }
            let kind = (!kind_raw.is_empty()).then(|| std::str::from_utf8(kind_raw).ok()).flatten();
            let event = (!event_raw.is_empty()).then(|| std::str::from_utf8(event_raw).ok()).flatten();
            if (!kind_raw.is_empty() && kind.is_none()) || (!event_raw.is_empty() && event.is_none()) {
                return None;
            }
            let verdict = match trust.admit(kind, event, trusted != 0, now) {
                Verdict::Deliver => 0u8,
                Verdict::DeliverUntrusted => 1u8,
                Verdict::Drop => 2u8,
            };
            write_input_trust(&mut w, &trust)?;
            w.u8(verdict)?;
            Some(w.done())
        }
        RuleOp::BoundSurface => {
            let mut seen = [0u64; MAX_SURFACES];
            for slot in &mut seen {
                let value = r.u64()?;
                if value != 0 && !(1..=MAX_SURFACE_TOKEN_BYTES as u64).contains(&(value >> 40)) {
                    return None;
                }
                *slot = value;
            }
            let (host_w, host_h, x, y, width, height) =
                (r.f64()?, r.f64()?, r.f64()?, r.f64()?, r.f64()?, r.f64()?);
            let token = r.rest();
            if token.len() > MAX_SURFACE_TOKEN_BYTES || w.data.len() != 65 {
                return None;
            }
            let ok = admit_surface(&mut seen, token, Rect { x, y, width, height }, host_w, host_h);
            for slot in seen {
                w.u64(slot)?;
            }
            w.u8(u8::from(ok))?;
            Some(w.done())
        }
        RuleOp::BoundResizeDiff => {
            let (old, new, top, bottom, from, to) =
                (r.f64()?, r.f64()?, r.f64()?, r.f64()?, r.f64()?, r.f64()?);
            let flags = r.u8()?;
            if !r.done() || flags > 3 || w.data.len() != 48 {
                return None;
            }
            let bounded = Resize {
                old,
                new,
                top,
                bottom,
                from: (flags & 1 != 0).then_some(from),
                to: (flags & 2 != 0).then_some(to),
                keeps_bottom: false,
            }
            .bounded();
            w.f64(bounded.old)?;
            w.f64(bounded.new)?;
            w.f64(bounded.top)?;
            w.f64(bounded.bottom)?;
            w.f64(bounded.from.unwrap_or(0.0))?;
            w.f64(bounded.to.unwrap_or(0.0))?;
            Some(w.done())
        }
        RuleOp::StartupGateReceive => {
            let mut gate = StartupGate::from_raw(r.u8()?, r.u8()?, r.u64()?)?;
            let byte_len = r.i64()?;
            let kind_raw = r.rest();
            if kind_raw.len() > 16 || w.data.len() != 10 {
                return None;
            }
            let kind = (!kind_raw.is_empty()).then(|| std::str::from_utf8(kind_raw).ok()).flatten();
            if !kind_raw.is_empty() && kind.is_none() {
                return None;
            }
            if let Ok(len) = usize::try_from(byte_len) {
                gate.receive(len, kind);
            }
            let (waits, has_ops, depth) = gate.to_raw();
            w.u8(waits)?;
            w.u8(has_ops)?;
            w.u64(depth)?;
            Some(w.done())
        }
        RuleOp::StageCanvasHeight => {
            let height = r.f64()?;
            if !r.done() || w.data.len() != 8 {
                return None;
            }
            w.f64(stage_canvas_height(height))?;
            Some(w.done())
        }
        RuleOp::StageLayoutInit => {
            let (width, height, scale, threshold, margin) = (r.f64()?, r.f64()?, r.f64()?, r.f64()?, r.f64()?);
            if !r.done() || w.data.len() != 65 {
                return None;
            }
            let layout = StageLayout::new(width, height, scale, threshold, margin);
            write_stage_layout(&mut w, &layout)?;
            Some(w.done())
        }
        RuleOp::StageLayoutResize => {
            let mut layout = read_stage_layout(&mut r)?;
            let (width, height, scale, threshold, margin) = (r.f64()?, r.f64()?, r.f64()?, r.f64()?, r.f64()?);
            if !r.done() || w.data.len() != 66 {
                return None;
            }
            let regrow = layout.resize(width, height, scale, threshold, margin);
            write_stage_layout(&mut w, &layout)?;
            w.u8(u8::from(regrow))?;
            Some(w.done())
        }
        RuleOp::StageLayoutViewport => {
            let mut layout = read_stage_layout(&mut r)?;
            let (top, height, threshold, margin) = (r.f64()?, r.f64()?, r.f64()?, r.f64()?);
            if !r.done() || w.data.len() != 66 {
                return None;
            }
            let regrow = layout.set_viewport(top, height, threshold, margin);
            write_stage_layout(&mut w, &layout)?;
            w.u8(u8::from(regrow))?;
            Some(w.done())
        }
        RuleOp::AcceptsSize => {
            let (width, height, scale) = (r.f64()?, r.f64()?, r.f64()?);
            if !r.done() || !w.done() {
                return None;
            }
            Some(accepts_size(width, height, scale))
        }
        RuleOp::AcceptsViewport => {
            let (top, height) = (r.f64()?, r.f64()?);
            if !r.done() || !w.done() {
                return None;
            }
            Some(accepts_viewport(top, height))
        }
        RuleOp::AcceptableSurfaceDescriptor => {
            if !w.done() {
                return None;
            }
            let Some((fmt, bpe, planes, width, height, stride, alloc)) = read_surface_descriptor(&mut r) else {
                return Some(false);
            };
            Some(acceptable_surface_descriptor(fmt, bpe, planes, width, height, stride, alloc))
        }
        RuleOp::SurfaceBudgetTake => {
            if !w.done() {
                return None;
            }
            let Some((fmt, bpe, planes, width, height, stride, alloc)) = read_surface_descriptor(&mut r) else {
                return Some(false);
            };
            if !acceptable_surface_descriptor(fmt, bpe, planes, width, height, stride, alloc) {
                return Some(false);
            }
            let Ok(mut budget) = SURFACE_BUDGET.lock() else {
                return Some(false);
            };
            Some(budget.take(alloc))
        }
        RuleOp::SurfaceBudgetGive => {
            let alloc = r.i64()?;
            if !r.done() || !w.done() {
                return None;
            }
            let Ok(alloc) = usize::try_from(alloc) else {
                return Some(false);
            };
            let Ok(mut budget) = SURFACE_BUDGET.lock() else {
                return Some(false);
            };
            Some(budget.give(alloc))
        }
        RuleOp::ValidColorMatrix => {
            if input.len() != 72 || !w.done() {
                return None;
            }
            let values = [
                r.f64()?, r.f64()?, r.f64()?,
                r.f64()?, r.f64()?, r.f64()?,
                r.f64()?, r.f64()?, r.f64()?,
            ];
            Some(valid_color_matrix(&values))
        }
        RuleOp::ValidSelectionColor => {
            if input.len() != 32 || !w.done() {
                return None;
            }
            let values = [r.f64()?, r.f64()?, r.f64()?, r.f64()?];
            Some(valid_selection_color(&values))
        }
        RuleOp::HeldSizesHold => {
            let mut window = HeldSizesWindow::from_raw(r.i64()?, r.i64()?)?;
            if !r.done() || w.data.len() != 17 {
                return None;
            }
            let dropped = window.hold_size()?;
            let (received, count) = window.to_raw();
            w.i64(received)?;
            w.i64(count)?;
            w.u8(u8::from(dropped))?;
            Some(w.done())
        }
        RuleOp::HeldSizesRelease => {
            let mut window = HeldSizesWindow::from_raw(r.i64()?, r.i64()?)?;
            let through = r.i64()?;
            if !r.done() || w.data.len() != 24 {
                return None;
            }
            let released = window.release_sizes(through);
            let (received, count) = window.to_raw();
            w.i64(received)?;
            w.i64(count)?;
            w.i64(i64::try_from(released).ok()?)?;
            Some(w.done())
        }
        RuleOp::PlanInputDispatch => {
            let kind = kind_from_tag(r.u8()?)?;
            let (x, y) = (r.f64()?, r.f64()?);
            let clicks = r.i64()?;
            let modifiers = r.u64()?;
            let (dx, dy) = (r.f64()?, r.f64()?);
            let (phase, momentum) = (r.u64()?, r.u64()?);
            if !r.done() || w.data.len() != 16 {
                return None;
            }
            let plan = plan_input_dispatch(kind, x, y, clicks, modifiers, dx, dy, phase, momentum)?;
            w.u8(plan.kind as u8)?;
            w.u8(u8::from(plan.reports_state))?;
            w.u8(plan.phase)?;
            w.u8(plan.momentum_phase)?;
            w.i32(plan.click_count)?;
            w.u64(plan.modifiers)?;
            Some(w.done())
        }
    }
}

fn widget_render_rule(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    dispatch_rule(id, input, output).unwrap_or(false)
}

loom_bridge::border! { fill telegram_widget_render_rule = widget_render_rule; }

#[cfg(test)]
mod tests {
    use super::*;
    use telegram_widget_render_wire::{
        Client, MAX_EVENT_BYTES, MAX_MAIN_BYTES, MAX_PLAIN_MESSAGE_BYTES, MAX_RESULT_MESSAGE_BYTES, PAYLOAD, Request,
        Service, encode_open_reply,
    };

    #[test]
    fn payload_header_rule_agrees_with_full_wire_contract() {
        for size in [0, 1, 63, 65531, PAYLOAD, PAYLOAD + 1] {
            for flag in [0, 1, 2, 255] {
                let mut wire = vec![flag];
                wire.extend_from_slice(&(size as u32).to_be_bytes());
                wire.resize(5 + size, 42);
                for body_len in [5, wire.len().saturating_sub(1), wire.len(), wire.len() + 1] {
                    let mut full = wire.clone();
                    full.resize(body_len, 42);
                    let mut inp = Vec::with_capacity(13);
                    inp.extend_from_slice(&(body_len as u64).to_le_bytes());
                    inp.push(flag);
                    inp.extend_from_slice(&(size as u32).to_be_bytes());
                    assert_eq!(widget_render_rule(RuleOp::PayloadHeader as u64, &inp, &mut []), Request::decode(1, &full).is_ok());
                }
            }
        }
        let mut valid = Vec::with_capacity(13);
        valid.extend_from_slice(&6u64.to_le_bytes());
        valid.push(0);
        valid.extend_from_slice(&1u32.to_be_bytes());
        assert!(widget_render_rule(RuleOp::PayloadHeader as u64, &valid, &mut []));
        assert!(!widget_render_rule(0, &valid, &mut []));
        assert!(!widget_render_rule(255, &valid, &mut []));
        assert!(!widget_render_rule(RuleOp::PayloadHeader as u64, &[], &mut []));
        assert!(!widget_render_rule(RuleOp::PayloadHeader as u64, &valid, &mut [0]));
    }

    #[test]
    fn menu_clean_title_bound_and_accepts_round_trip() {
        let raw = "A\u{202E}\x07\u{2028}\u{E000}B";
        let mut out = vec![0u8; 4 + raw.len()];
        assert!(widget_render_rule(RuleOp::MenuCleanTitle as u64, raw.as_bytes(), &mut out));
        let len = u32::from_le_bytes(out[0..4].try_into().unwrap()) as usize;
        assert_eq!(&out[4..4 + len], b"AB");
        assert!(!widget_render_rule(RuleOp::MenuCleanTitle as u64, raw.as_bytes(), &mut [0u8; 4]));

        let mut bound_in = Vec::new();
        for v in [25.0f64, 20.0, -5.0, 3.25, 99.0, 5.5] {
            bound_in.extend_from_slice(&v.to_le_bytes());
        }
        bound_in.extend_from_slice(&1i64.to_le_bytes());
        bound_in.push(0);
        let mut bound_out = [0u8; 40];
        assert!(widget_render_rule(RuleOp::MenuBound as u64, &bound_in, &mut bound_out));
        assert_eq!(f64::from_le_bytes(bound_out[0..8].try_into().unwrap()), 0.0);
        assert_eq!(f64::from_le_bytes(bound_out[8..16].try_into().unwrap()), 3.25);
        assert_eq!(f64::from_le_bytes(bound_out[16..24].try_into().unwrap()), 25.0);
        assert_eq!(f64::from_le_bytes(bound_out[24..32].try_into().unwrap()), 5.5);
        assert_eq!(f64::from_le_bytes(bound_out[32..40].try_into().unwrap()), 11.25);
        assert!(!widget_render_rule(RuleOp::MenuBound as u64, &bound_in, &mut [0u8; 39]));

        let mut acc_in = Vec::new();
        acc_in.extend_from_slice(&1i64.to_le_bytes());
        acc_in.extend_from_slice(&[3, 1, 0]);
        assert!(widget_render_rule(RuleOp::MenuAccepts as u64, &acc_in, &mut []));
        acc_in[0] = 0;
        assert!(!widget_render_rule(RuleOp::MenuAccepts as u64, &acc_in, &mut []));
        acc_in[0] = 2;
        assert!(!widget_render_rule(RuleOp::MenuAccepts as u64, &acc_in, &mut []));
    }

    #[test]
    fn header_only_channel_and_reply_rules_round_trip() {
        let mut px_in = Vec::new();
        px_in.extend_from_slice(&300.5f64.to_le_bytes());
        px_in.extend_from_slice(&200.5f64.to_le_bytes());
        px_in.extend_from_slice(&2.0f64.to_le_bytes());
        let mut px_out = [0u8; 16];
        assert!(widget_render_rule(RuleOp::PixelSize as u64, &px_in, &mut px_out));
        assert_eq!(i64::from_le_bytes(px_out[0..8].try_into().unwrap()), 601);
        assert_eq!(i64::from_le_bytes(px_out[8..16].try_into().unwrap()), 401);

        let encoded = encode_open_reply(Some("fail")).unwrap();
        let mut open_in = Vec::new();
        open_in.extend_from_slice(&(encoded.len() as u64).to_le_bytes());
        open_in.extend_from_slice(&encoded[..5]);
        let mut open_out = [0u8; 5];
        assert!(widget_render_rule(RuleOp::DecodeOpenReply as u64, &open_in, &mut open_out));
        assert_eq!(open_out[0], 1);
        assert_eq!(u32::from_le_bytes(open_out[1..5].try_into().unwrap()), 4);
        assert!(!widget_render_rule(RuleOp::DecodeOpenReply as u64, &open_in, &mut [0u8; 4]));

        let (sh, sb) = Service::Open { theme: "dark", width: 320.0, scale: 2.0, settings: &[1, 2, 3] }.encode().unwrap();
        let mut srv_in = Vec::new();
        srv_in.extend_from_slice(&sh.kind.to_le_bytes());
        srv_in.push(u8::from(sh.reply));
        srv_in.extend_from_slice(&(sh.files as u32).to_le_bytes());
        srv_in.extend_from_slice(&(sh.surfaces as u32).to_le_bytes());
        srv_in.extend_from_slice(&(sb.len() as u64).to_le_bytes());
        srv_in.extend_from_slice(&sb[0..4]);
        srv_in.extend_from_slice(&sb[8..28]);
        let mut srv_out = [0u8; 24];
        assert!(widget_render_rule(RuleOp::DecodeServiceChannel as u64, &srv_in, &mut srv_out));
        assert_eq!(u32::from_le_bytes(srv_out[0..4].try_into().unwrap()), 4);
        assert_eq!(u32::from_le_bytes(srv_out[4..8].try_into().unwrap()), 3);
        assert_eq!(f64::from_le_bytes(srv_out[8..16].try_into().unwrap()), 320.0);
        assert_eq!(f64::from_le_bytes(srv_out[16..24].try_into().unwrap()), 2.0);
        assert!(!widget_render_rule(RuleOp::DecodeServiceChannel as u64, &srv_in, &mut [0u8; 20]));

        let payload = vec![7u8; 1024];
        let (ch, cb) = Client::Prepared(999, &payload).encode().unwrap();
        let mut cli_in = Vec::new();
        cli_in.extend_from_slice(&ch.kind.to_le_bytes());
        cli_in.push(u8::from(ch.reply));
        cli_in.extend_from_slice(&(ch.files as u32).to_le_bytes());
        cli_in.extend_from_slice(&(ch.surfaces as u32).to_le_bytes());
        cli_in.push(u8::from(ch.frame_surface));
        cli_in.extend_from_slice(&(cb.len() as u64).to_le_bytes());
        cli_in.extend_from_slice(&cb[0..12]);
        let mut cli_out = [0u8; 12];
        assert!(widget_render_rule(RuleOp::DecodeClientChannel as u64, &cli_in, &mut cli_out));
        assert_eq!(i64::from_le_bytes(cli_out[0..8].try_into().unwrap()), 999);
        assert_eq!(u32::from_le_bytes(cli_out[8..12].try_into().unwrap()), 1024);
    }

    #[test]
    fn admission_rate_budget_diag_and_text_rules_round_trip() {
        let mut rate_state = Vec::new();
        rate_state.extend_from_slice(&2i64.to_le_bytes());
        rate_state.extend_from_slice(&10i64.to_le_bytes());
        rate_state.extend_from_slice(&0.0f64.to_le_bytes());
        rate_state.extend_from_slice(&0u64.to_le_bytes());
        rate_state.extend_from_slice(&0u64.to_le_bytes());

        let mut rate_in = rate_state.clone();
        rate_in.extend_from_slice(&10i64.to_le_bytes());
        rate_in.extend_from_slice(&5.0f64.to_le_bytes());
        let mut rate_out = [0u8; 41];
        assert!(widget_render_rule(RuleOp::InboundRateAllows as u64, &rate_in, &mut rate_out));
        assert_eq!(rate_out[40], 1);
        assert!(!widget_render_rule(RuleOp::InboundRateAllows as u64, &rate_in, &mut [0u8; 40]));

        let mut bad_rate = rate_state.clone();
        bad_rate.extend_from_slice(&(-1i64).to_le_bytes());
        bad_rate.extend_from_slice(&5.0f64.to_le_bytes());
        assert!(!widget_render_rule(RuleOp::InboundRateAllows as u64, &bad_rate, &mut rate_out));

        let mut budget_in = vec![0u8; 17];
        budget_in.extend_from_slice(&(MAX_MAIN_BYTES as i64).to_le_bytes());
        let mut budget_out = [0u8; 18];
        assert!(widget_render_rule(RuleOp::MainBudgetTake as u64, &budget_in, &mut budget_out));
        assert_eq!(budget_out[17], 1);
        assert_eq!(budget_out[16], 0);
        let mut neg_take = budget_out[..17].to_vec();
        neg_take.extend_from_slice(&(-1i64).to_le_bytes());
        assert!(widget_render_rule(RuleOp::MainBudgetTake as u64, &neg_take, &mut budget_out));
        assert_eq!(budget_out[17], 0);
        assert_eq!(budget_out[16], 1);

        let mut diag_in = vec![0u8; 24];
        diag_in.extend_from_slice(&10.0f64.to_le_bytes());
        let mut diag_out = [0u8; 25];
        assert!(widget_render_rule(RuleOp::DiagGateAdmit as u64, &diag_in, &mut diag_out));
        assert_eq!(diag_out[24], 1);
        let mut finished = [0u8; 24];
        assert!(widget_render_rule(RuleOp::DiagGateFinish as u64, &diag_out[..24], &mut finished));
        assert!(!widget_render_rule(RuleOp::DiagGateFinish as u64, &finished, &mut [0u8; 24]));

        let check_msg = |size: i64, is_input: u8, kind: &[u8]| {
            let mut inp = Vec::new();
            inp.extend_from_slice(&size.to_le_bytes());
            inp.push(is_input);
            inp.extend_from_slice(kind);
            widget_render_rule(RuleOp::InboundMessageAllows as u64, &inp, &mut [])
        };
        assert!(check_msg(MAX_EVENT_BYTES as i64, 0, b"event"));
        assert!(!check_msg((MAX_EVENT_BYTES + 1) as i64, 0, b"event"));
        assert!(check_msg(MAX_PLAIN_MESSAGE_BYTES as i64, 1, b"event"));
        assert!(!check_msg((MAX_PLAIN_MESSAGE_BYTES + 1) as i64, 1, b"event"));
        assert!(check_msg(MAX_RESULT_MESSAGE_BYTES as i64, 0, b"result"));
        assert!(!check_msg((MAX_RESULT_MESSAGE_BYTES + 1) as i64, 0, b"result"));
        assert!(!check_msg(0, 0, b"result"));
        assert!(!check_msg(-1, 0, b"result"));

        let mut cost_in = Vec::new();
        cost_in.extend_from_slice(&100i64.to_le_bytes());
        cost_in.extend_from_slice(&200i64.to_le_bytes());
        cost_in.extend_from_slice(&10i64.to_le_bytes());
        cost_in.extend_from_slice(&100i64.to_le_bytes());
        let mut cost_out = [0u8; 8];
        assert!(widget_render_rule(RuleOp::InboundMessageCost as u64, &cost_in, &mut cost_out));
        assert_eq!(i64::from_le_bytes(cost_out), 200 * 4 + 10 * 64);

        let sample = "é🎁!".as_bytes();
        let mut text_in = Vec::new();
        text_in.extend_from_slice(&5i64.to_le_bytes());
        text_in.extend_from_slice(&2i64.to_le_bytes());
        text_in.extend_from_slice(&sample[2..6]);
        let mut text_out = [0u8; 8];
        assert!(widget_render_rule(RuleOp::BoundedTextLen as u64, &text_in, &mut text_out));
        assert_eq!(i64::from_le_bytes(text_out), 2);
    }

    #[test]
    fn trust_surface_and_resize_rules_round_trip() {
        let mut trust = Vec::with_capacity(35);
        for _ in 0..4 {
            trust.extend_from_slice(&f64::NEG_INFINITY.to_le_bytes());
        }
        trust.extend_from_slice(&[0, 0xFF, 0]);

        let mut step_in = trust.clone();
        step_in.extend_from_slice(&1u64.to_le_bytes());
        step_in.extend_from_slice(&10.0f64.to_le_bytes());
        let mut step_out = [0u8; 35];
        assert!(widget_render_rule(RuleOp::InputTrustStep as u64, &step_in, &mut step_out));
        trust = step_out.to_vec();

        let mut menu_in = trust.clone();
        menu_in.extend_from_slice(&11.0f64.to_le_bytes());
        assert!(widget_render_rule(RuleOp::InputTrustAllowsMenu as u64, &menu_in, &mut []));
        let mut menu_late = trust.clone();
        menu_late.extend_from_slice(&11.0001f64.to_le_bytes());
        assert!(!widget_render_rule(RuleOp::InputTrustAllowsMenu as u64, &menu_late, &mut []));

        let mut admit_in = trust.clone();
        admit_in.push(1);
        admit_in.extend_from_slice(&10.5f64.to_le_bytes());
        admit_in.push(5);
        admit_in.extend_from_slice(b"event");
        admit_in.extend_from_slice(b"pointerdown");
        let mut admit_out = [0u8; 36];
        assert!(widget_render_rule(RuleOp::InputTrustAdmit as u64, &admit_in, &mut admit_out));
        assert_eq!(admit_out[35], 0);
        assert!(!widget_render_rule(RuleOp::InputTrustAdmit as u64, &admit_in, &mut [0u8; 35]));

        let mut seen = [0u8; 64];
        let mut surf_in = seen.to_vec();
        for v in [100.0f64, 100.0, 0.0, 0.0, 10.0, 10.0] {
            surf_in.extend_from_slice(&v.to_le_bytes());
        }
        surf_in.extend_from_slice(b"42");
        let mut surf_out = [0u8; 65];
        assert!(widget_render_rule(RuleOp::BoundSurface as u64, &surf_in, &mut surf_out));
        assert_eq!(surf_out[64], 1);
        seen.copy_from_slice(&surf_out[..64]);
        let mut dup_in = seen.to_vec();
        dup_in.extend_from_slice(&surf_in[64..]);
        assert!(widget_render_rule(RuleOp::BoundSurface as u64, &dup_in, &mut surf_out));
        assert_eq!(surf_out[64], 0);

        let mut diff_in = Vec::new();
        for v in [50000.0f64, f64::INFINITY, f64::NAN, 20000.0, -2.0, 500.0] {
            diff_in.extend_from_slice(&v.to_le_bytes());
        }
        diff_in.push(3);
        let mut diff_out = [0u8; 48];
        assert!(widget_render_rule(RuleOp::BoundResizeDiff as u64, &diff_in, &mut diff_out));
        assert_eq!(f64::from_le_bytes(diff_out[0..8].try_into().unwrap()), 16384.0);
        assert_eq!(f64::from_le_bytes(diff_out[8..16].try_into().unwrap()), 0.0);
        assert_eq!(f64::from_le_bytes(diff_out[16..24].try_into().unwrap()), 0.0);
        assert_eq!(f64::from_le_bytes(diff_out[24..32].try_into().unwrap()), 16384.0);
        assert_eq!(f64::from_le_bytes(diff_out[32..40].try_into().unwrap()), 0.0);
        assert_eq!(f64::from_le_bytes(diff_out[40..48].try_into().unwrap()), 500.0);
        assert!(!widget_render_rule(RuleOp::BoundResizeDiff as u64, &diff_in, &mut [0u8; 47]));
    }

    #[test]
    fn startup_stage_surface_color_held_and_dispatch_rules_round_trip() {
        use telegram_widget_render_wire::{
            BGRA_PIXEL_FORMAT, KEYBOARD_MODIFIER_MASK, MAX_BYTES, MAX_HELD_SIZES, MAX_STARTUP_MESSAGE_BYTES,
            STAGE_DEFAULT_MARGIN, WINDOW_THRESHOLD,
        };

        let mut gate = [1u8, 0, 0, 0, 0, 0, 0, 0, 0, 0];
        let step_gate = |state: &mut [u8; 10], len: i64, kind: &[u8]| {
            let mut inp = state.to_vec();
            inp.extend_from_slice(&len.to_le_bytes());
            inp.extend_from_slice(kind);
            let mut out = [0u8; 10];
            assert!(widget_render_rule(RuleOp::StartupGateReceive as u64, &inp, &mut out));
            *state = out;
        };
        step_gate(&mut gate, (MAX_STARTUP_MESSAGE_BYTES + 1) as i64, b"ops");
        assert_eq!(gate[0], 1);
        step_gate(&mut gate, 20, b"beginTask");
        step_gate(&mut gate, 20, b"ops");
        assert_eq!(gate[0], 1);
        step_gate(&mut gate, 20, b"endTask");
        assert_eq!(gate[0], 0);
        assert!(!widget_render_rule(RuleOp::StartupGateReceive as u64, &[2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0], &mut [0u8; 10]));

        let mut ch_out = [0u8; 8];
        assert!(widget_render_rule(RuleOp::StageCanvasHeight as u64, &1624.0f64.to_le_bytes(), &mut ch_out));
        assert_eq!(f64::from_le_bytes(ch_out), 1664.0);
        assert!(!widget_render_rule(RuleOp::StageCanvasHeight as u64, &1624.0f64.to_le_bytes(), &mut [0u8; 7]));

        let mut init_in = Vec::new();
        for v in [320.0f64, 3000.0, 2.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN] {
            init_in.extend_from_slice(&v.to_le_bytes());
        }
        let mut stage_state = [0u8; 65];
        assert!(widget_render_rule(RuleOp::StageLayoutInit as u64, &init_in, &mut stage_state));
        assert_eq!(f64::from_le_bytes(stage_state[24..32].try_into().unwrap()), 2560.0);

        let mut vp_in = stage_state.to_vec();
        for v in [100.0f64, 600.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN] {
            vp_in.extend_from_slice(&v.to_le_bytes());
        }
        let mut vp_out = [0u8; 66];
        assert!(widget_render_rule(RuleOp::StageLayoutViewport as u64, &vp_in, &mut vp_out));
        assert_eq!(vp_out[65], 1);
        assert_eq!(f64::from_le_bytes(vp_out[24..32].try_into().unwrap()), 1664.0);
        stage_state.copy_from_slice(&vp_out[..65]);

        let mut rs_in = stage_state.to_vec();
        for v in [320.0f64, 3000.0, 3.0, WINDOW_THRESHOLD, STAGE_DEFAULT_MARGIN] {
            rs_in.extend_from_slice(&v.to_le_bytes());
        }
        let mut rs_out = [0u8; 66];
        assert!(widget_render_rule(RuleOp::StageLayoutResize as u64, &rs_in, &mut rs_out));
        assert_eq!(rs_out[65], 1);
        assert_eq!(f64::from_le_bytes(rs_out[32..40].try_into().unwrap()), 3.0);

        let mut sz_in = Vec::new();
        for v in [4096.0f64, 16384.0, 4.0] {
            sz_in.extend_from_slice(&v.to_le_bytes());
        }
        assert!(widget_render_rule(RuleOp::AcceptsSize as u64, &sz_in, &mut []));
        let mut bad_sz = Vec::new();
        for v in [4096.0_f64.next_up(), 100.0, 2.0] {
            bad_sz.extend_from_slice(&v.to_le_bytes());
        }
        assert!(!widget_render_rule(RuleOp::AcceptsSize as u64, &bad_sz, &mut []));

        let mut av_in = Vec::new();
        for v in [0.0f64, 16384.0] {
            av_in.extend_from_slice(&v.to_le_bytes());
        }
        assert!(widget_render_rule(RuleOp::AcceptsViewport as u64, &av_in, &mut []));
        let mut bad_av = Vec::new();
        for v in [-16384.0f64, 100.0] {
            bad_av.extend_from_slice(&v.to_le_bytes());
        }
        assert!(!widget_render_rule(RuleOp::AcceptsViewport as u64, &bad_av, &mut []));

        let mut desc = Vec::new();
        desc.extend_from_slice(&u64::from(BGRA_PIXEL_FORMAT).to_le_bytes());
        for v in [4i64, 0, 4096, 16384, 16384, MAX_BYTES as i64] {
            desc.extend_from_slice(&v.to_le_bytes());
        }
        assert!(widget_render_rule(RuleOp::AcceptableSurfaceDescriptor as u64, &desc, &mut []));
        assert!(widget_render_rule(RuleOp::SurfaceBudgetTake as u64, &desc, &mut []));
        assert!(widget_render_rule(RuleOp::SurfaceBudgetTake as u64, &desc, &mut []));
        assert!(!widget_render_rule(RuleOp::SurfaceBudgetTake as u64, &desc, &mut []));
        assert!(widget_render_rule(RuleOp::SurfaceBudgetGive as u64, &(MAX_BYTES as i64).to_le_bytes(), &mut []));
        assert!(widget_render_rule(RuleOp::SurfaceBudgetTake as u64, &desc, &mut []));
        assert!(widget_render_rule(RuleOp::SurfaceBudgetGive as u64, &(MAX_BYTES as i64).to_le_bytes(), &mut []));
        assert!(widget_render_rule(RuleOp::SurfaceBudgetGive as u64, &(MAX_BYTES as i64).to_le_bytes(), &mut []));
        assert!(!widget_render_rule(RuleOp::SurfaceBudgetGive as u64, &1i64.to_le_bytes(), &mut []));

        let mut cm = Vec::new();
        for v in [1.0f64, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, -4.0] {
            cm.extend_from_slice(&v.to_le_bytes());
        }
        assert!(widget_render_rule(RuleOp::ValidColorMatrix as u64, &cm, &mut []));
        cm[64..72].copy_from_slice(&4.0_f64.next_up().to_le_bytes());
        assert!(!widget_render_rule(RuleOp::ValidColorMatrix as u64, &cm, &mut []));

        let mut sc = Vec::new();
        for v in [0.0f64, 0.5, 1.0, 1.0] {
            sc.extend_from_slice(&v.to_le_bytes());
        }
        assert!(widget_render_rule(RuleOp::ValidSelectionColor as u64, &sc, &mut []));
        sc[24..32].copy_from_slice(&1.0_f64.next_up().to_le_bytes());
        assert!(!widget_render_rule(RuleOp::ValidSelectionColor as u64, &sc, &mut []));

        let mut held = [0u8; 16];
        let mut hold_out = [0u8; 17];
        for i in 0..=MAX_HELD_SIZES {
            assert!(widget_render_rule(RuleOp::HeldSizesHold as u64, &held, &mut hold_out));
            assert_eq!(hold_out[16], u8::from(i == MAX_HELD_SIZES));
            held.copy_from_slice(&hold_out[..16]);
        }
        let mut rel_in = held.to_vec();
        rel_in.extend_from_slice(&2i64.to_le_bytes());
        let mut rel_out = [0u8; 24];
        assert!(widget_render_rule(RuleOp::HeldSizesRelease as u64, &rel_in, &mut rel_out));
        assert_eq!(i64::from_le_bytes(rel_out[16..24].try_into().unwrap()), 1);

        let mut disp_in = vec![Kind::Down as u8];
        disp_in.extend_from_slice(&10.0f64.to_le_bytes());
        disp_in.extend_from_slice(&20.0f64.to_le_bytes());
        disp_in.extend_from_slice(&9i64.to_le_bytes());
        disp_in.extend_from_slice(&u64::MAX.to_le_bytes());
        disp_in.extend_from_slice(&0.0f64.to_le_bytes());
        disp_in.extend_from_slice(&0.0f64.to_le_bytes());
        disp_in.extend_from_slice(&4u64.to_le_bytes());
        disp_in.extend_from_slice(&u64::MAX.to_le_bytes());
        let mut disp_out = [0u8; 16];
        assert!(widget_render_rule(RuleOp::PlanInputDispatch as u64, &disp_in, &mut disp_out));
        assert_eq!(disp_out[0], Kind::Down as u8);
        assert_eq!(disp_out[1], 1);
        assert_eq!(disp_out[2], 4);
        assert_eq!(disp_out[3], 255);
        assert_eq!(i32::from_le_bytes(disp_out[4..8].try_into().unwrap()), 3);
        assert_eq!(u64::from_le_bytes(disp_out[8..16].try_into().unwrap()), KEYBOARD_MODIFIER_MASK);
        assert!(!widget_render_rule(RuleOp::PlanInputDispatch as u64, &disp_in, &mut [0u8; 15]));
    }
}
