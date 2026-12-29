use std::{env, hint::black_box, time::Instant};
use telegram_call_parts::{Film, Header};

fn film(count: usize, frame: usize) -> Vec<u8> {
    let mut b = Vec::with_capacity(9 + count * (9 + frame));
    b.push(1);
    b.extend(1280u16.to_be_bytes());
    b.extend(720u16.to_be_bytes());
    b.extend((count as u32).to_be_bytes());
    for i in 0..count {
        b.extend(((i * 1000) as u32).to_be_bytes());
        b.push(u8::from(i == 0));
        b.extend((frame as u32).to_be_bytes());
        b.resize(b.len() + frame, 0x41);
    }
    b
}

fn tl(out: &mut Vec<u8>, n: usize, byte: u8) {
    let head = if n >= 254 {
        out.push(254);
        out.extend(&n.to_le_bytes()[..3]);
        4
    } else {
        out.push(n as u8);
        1
    };
    out.resize(out.len() + n, byte);
    out.resize(out.len() + (4 - (head + n) % 4) % 4, 0);
}

fn header(text_count: usize, payload_count: usize) -> Vec<u8> {
    let mut b = 0xa12e810d_u32.to_le_bytes().to_vec();
    b.extend([3, b'm', b'p', b'4']);
    b.extend(1_i32.to_le_bytes());
    b.extend(1_i32.to_le_bytes());
    b.extend(0_i32.to_le_bytes());
    tl(&mut b, text_count, 0x61);
    b.extend(90_i32.to_le_bytes());
    b.extend(1_i32.to_le_bytes());
    b.resize(b.len() + payload_count, 0x41);
    b
}

fn main() {
    let a: Vec<_> = env::args().skip(1).collect();
    let (n, z, rounds) = (a[1].parse().unwrap(), a[2].parse().unwrap(), a[3].parse::<usize>().unwrap());
    let body = if a[0] == "film" { film(n, z) } else { header(n, z) };
    let now = Instant::now();
    let mut sum = 0;
    for _ in 0..rounds {
        if a[0] == "film" {
            if let Some(f) = black_box(Film::read(black_box(&body))) { sum += f.frames.len(); }
        } else if let Some(h) = black_box(Header::read(black_box(&body))) { sum += h.slice.len(); }
    }
    println!("{} {} {}", now.elapsed().as_secs_f64()*1000.0, sum, body.len());
}
