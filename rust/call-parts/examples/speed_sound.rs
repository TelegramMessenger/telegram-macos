use std::{env,hint::black_box,time::Instant};
use telegram_call_parts::Sound;
fn main() {
 let a:Vec<_>=env::args().skip(1).map(|s|s.parse::<usize>().unwrap()).collect();
 let (count,size,rounds)=(a[0],a[1],a[2]); let mut d=Vec::new();
 d.extend(1000u32.to_be_bytes());d.extend(4u32.to_be_bytes());
 for i in 0..4 {let name=format!("endpoint{i}");d.extend((name.len() as u32).to_be_bytes());d.extend(name.as_bytes());d.extend((i+1u32).to_be_bytes());}
 d.extend((count as u32).to_be_bytes());
 for i in 0..count {d.extend((i as u32).to_be_bytes());d.extend(0u32.to_be_bytes());d.extend((size as u32).to_be_bytes());d.resize(d.len()+size,0x41);}
 let now=Instant::now();let mut sum=0;
 for _ in 0..rounds {if let Some(s)=black_box(Sound::read(black_box(&d))) {sum+=s.voices.len()+s.video_channels.len();}}
 println!("{} {} {}",now.elapsed().as_secs_f64()*1000.0,sum,d.len());
}
