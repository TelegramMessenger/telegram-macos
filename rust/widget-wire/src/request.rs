#![forbid(unsafe_code)]
use telegram_isolated_payload::{Reader, Writer};

pub const MAX_REQUEST_BYTES: usize = 32 << 20;
pub const MAX_LIST_ENTRIES: usize = 4096;
const MAX_NAME: usize = 64;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Call {
    Reset, SetTheme, Ops, Binary, Query, QueryForRenderer, RewriteMediaQuery,
    Listen, PreventDefault, Anim, MarkLoaded, Warm, Policy, NativeScrolling,
    NativeModel, CollectGarbage, Icons,
}

impl Call {
    pub fn from_name(name: &str) -> Option<Self> {
        use Call::*;
        Some(match name {
            "reset"=>Reset,"setTheme"=>SetTheme,"ops"=>Ops,"binary"=>Binary,
            "query"=>Query,"queryForRenderer"=>QueryForRenderer,"rewriteMediaQuery"=>RewriteMediaQuery,
            "listen"=>Listen,"preventDefault"=>PreventDefault,"anim"=>Anim,
            "markLoaded"=>MarkLoaded,"warm"=>Warm,"policy"=>Policy,"nativeScrolling"=>NativeScrolling,
            "nativeModel"=>NativeModel,"collectGarbage"=>CollectGarbage,"icons"=>Icons,
            _=>return None,
        })
    }

    pub fn name(self) -> &'static str {
        use Call::*;
        match self {
            Reset=>"reset",SetTheme=>"setTheme",Ops=>"ops",Binary=>"binary",
            Query=>"query",QueryForRenderer=>"queryForRenderer",RewriteMediaQuery=>"rewriteMediaQuery",
            Listen=>"listen",PreventDefault=>"preventDefault",Anim=>"anim",
            MarkLoaded=>"markLoaded",Warm=>"warm",Policy=>"policy",NativeScrolling=>"nativeScrolling",
            NativeModel=>"nativeModel",CollectGarbage=>"collectGarbage",Icons=>"icons",
        }
    }

    pub fn needs_answer(self) -> bool {
        matches!(self, Self::Reset|Self::SetTheme|Self::Ops|Self::Binary|Self::Query|Self::QueryForRenderer|Self::RewriteMediaQuery|Self::Listen|Self::PreventDefault|Self::Anim)
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Request<'a> {
    pub call: Call,
    pub text: Option<&'a str>,
    pub texts: Option<Vec<&'a str>>,
    pub flag: Option<bool>,
    pub words: Option<&'a [u8]>,
    pub strings: Option<&'a [u8]>,
    pub canvas: Option<&'a [u8]>,
}

impl<'a> Request<'a> {
    pub fn decode(bytes: &'a [u8], maximum: usize) -> Option<Self> {
        if bytes.len() > maximum { return None; }
        let mut r = Reader(bytes);
        let call = Call::from_name(r.text(MAX_NAME)?)?;
        let text = r.optional(|r| r.text(MAX_REQUEST_BYTES))?;
        let texts = r.optional(|r| {
            let count = r.count(MAX_LIST_ENTRIES)?;
            if count > r.0.len()/4 { return None; }
            (0..count).map(|_| r.text(MAX_REQUEST_BYTES)).collect()
        })?;
        let flag = r.optional(Reader::flag)?;
        let words = r.optional(|r| r.bytes(MAX_REQUEST_BYTES))?;
        let strings = r.optional(|r| r.bytes(MAX_REQUEST_BYTES))?;
        let canvas = r.optional(|r| r.bytes(MAX_REQUEST_BYTES))?;
        r.end(Self{call,text,texts,flag,words,strings,canvas})
    }

    pub fn encode(&self) -> Option<Vec<u8>> {
        let mut count=4+self.call.name().len()+6;
        for data in [self.text.map(str::as_bytes),self.words,self.strings,self.canvas].into_iter().flatten() {
            count=count.checked_add(4)?.checked_add(data.len())?;
        }
        if let Some(texts)=&self.texts {
            count=count.checked_add(4)?;
            for text in texts {count=count.checked_add(4)?.checked_add(text.len())?;}
        }
        if self.flag.is_some() {count=count.checked_add(1)?;}
        let mut out=Vec::new();
        out.try_reserve_exact(count).ok()?;
        let mut w=Writer(out);
        w.text(self.call.name())?;
        w.optional(self.text, Writer::text)?;
        w.optional(self.texts.as_deref(), |w, v| {w.count(v.len())?;for text in v { w.text(text)?; } Some(())})?;
        w.optional(self.flag,|w,v| {w.flag(v);Some(())})?;
        for data in [self.words,self.strings,self.canvas] {w.optional(data,Writer::bytes)?;}
        Some(w.0)
    }
}
