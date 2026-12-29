use std::io::{self, Read, Write, BufReader, BufWriter};
use telegram_call_parts::{Film, Header};
fn word(out: &mut Vec<u8>, value: u32) { out.extend(value.to_be_bytes()); }
fn bytes(out: &mut Vec<u8>, value: &[u8]) { word(out, value.len() as u32); out.extend(value); }
fn answer(kind: u8, data: &[u8]) -> Vec<u8> {
    let mut out=vec![1];
    if kind == 0 {
        let Some(film)=Film::read(data) else {return vec![0]};
        out.push(film.codec);out.extend(film.width.to_be_bytes());out.extend(film.height.to_be_bytes());word(&mut out,0);word(&mut out,film.frames.len() as u32);
        for f in film.frames {word(&mut out,f.microseconds);out.push(u8::from(f.is_key));bytes(&mut out,f.bytes);}
    } else {
        let Some(h)=Header::read(data) else {return vec![0]};
        bytes(&mut out,h.container.as_bytes());out.extend(h.rotation.to_be_bytes());bytes(&mut out,h.slice);
    }
    out
}
fn main()->io::Result<()> {
    let mut input=BufReader::new(io::stdin().lock());let mut output=BufWriter::new(io::stdout().lock());
    let mut h=[0;5]; loop {
        if input.read(&mut h[..1])? == 0 {break} input.read_exact(&mut h[1..])?;
        let n=u32::from_be_bytes(h[1..].try_into().unwrap()) as usize;
        if h[0] > 3 || n > 40 << 20 { return Err(io::Error::new(io::ErrorKind::InvalidData, "corpus entry too large or unknown kind")); }
        let mut data=vec![0;n+3];input.read_exact(&mut data[3..])?;
        let result=answer(h[0]&1,&data[3..]);output.write_all(&(result.len() as u32).to_be_bytes())?;output.write_all(&result)?;
    } output.flush()
}
