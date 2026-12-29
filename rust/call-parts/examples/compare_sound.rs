use std::io::{self, Read, Write, BufReader, BufWriter};
use telegram_call_parts::Sound;
fn word(dst:&mut Vec<u8>,n:u32){dst.extend(n.to_be_bytes())}
fn bytes(dst:&mut Vec<u8>,b:&[u8]){word(dst,b.len() as u32);dst.extend(b)}
fn answer(data:&[u8])->Vec<u8>{
 let Some(s)=Sound::read(data) else {return vec![0]};
 let mut channels=s.video_channels; channels.sort_by(|x,y|x.0.as_bytes().cmp(y.0.as_bytes()));
 let mut b=vec![1];word(&mut b,s.milliseconds);word(&mut b,channels.len() as u32);
 for (name,n) in channels {bytes(&mut b,name.as_bytes());b.extend(n.to_be_bytes());}
 word(&mut b,s.voices.len() as u32);
 for v in s.voices {word(&mut b,v.source);word(&mut b,v.start);bytes(&mut b,v.samples)}
 b
}
fn main()->io::Result<()>{
 let mut inp=BufReader::new(io::stdin().lock());let mut out=BufWriter::new(io::stdout().lock());
 let mut h=[0;5]; loop {
 if inp.read(&mut h[..1])? == 0 {break} inp.read_exact(&mut h[1..])?;
 let n=u32::from_be_bytes(h[1..].try_into().unwrap()) as usize;
 if n>32<<20 {return Err(io::Error::new(io::ErrorKind::InvalidData,"corpus length"))}
 let mut b=vec![0;n+2];inp.read_exact(&mut b[2..])?;let r=answer(&b[2..]);out.write_all(&(r.len() as u32).to_be_bytes())?;out.write_all(&r)?;
 }out.flush()
}
