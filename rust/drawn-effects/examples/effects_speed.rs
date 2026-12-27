use std::error::Error;
use std::time::Instant;
use telegram_drawn_effects::{Canvas, Dust, Picture, Rain, STATES, Track, draw_grains, draw_track};

fn measure(name: &str, rounds: usize, mut draw: impl FnMut(usize) -> usize) {
    let mut bytes = 0;
    let mut times = (0..rounds)
        .map(|round| {
            let start = Instant::now();
            bytes = draw(round);
            start.elapsed().as_nanos() as f64 / 1000.0
        })
        .collect::<Vec<_>>();
    times.sort_by(f64::total_cmp);
    println!(
        "{name}: min {:.1} median {:.1} worst {:.1} us, {bytes} bytes",
        times[0],
        times[rounds / 2],
        times[rounds - 1]
    );
}

fn main() -> Result<(), Box<dyn Error>> {
    let rounds = std::env::args().nth(1).map_or(Ok(200), |rounds| rounds.parse())?;
    let mut state = 88_172_645_463_325_252u64;
    let mut next = || {
        state ^= state << 13;
        state ^= state >> 7;
        state ^= state << 17;
        state >> 24
    };
    let (symbols, noise): (Vec<u8>, Vec<u8>) =
        ((0..512 * 512 * 4).map(|_| next() as u8).collect(), (0..256 * 256 * 4).map(|_| next() as u8).collect());
    let symbols = Picture::new(512, 512, &symbols).ok_or("symbols")?;
    let noise = Picture::new(256, 256, &noise).ok_or("noise")?;
    let mut states = vec![[0.0; 4]; STATES];
    states[0] = [165.0, 3.0, 0.5, 0.0];
    let grains = (0..11_520).map(|_| {
        let mut part = |limit: f32| (next() % 1000) as f32 / 1000.0 * limit;
        [part(330.0), part(94.0), 0.2 + part(0.6), part(1.4) - 0.9, part(1.0), 0.0, 0.0, 0.0]
    });
    let grains = grains.collect::<Vec<_>>();
    for scale in [1, 2] {
        let (width, height) = (380 * scale, 356 * scale);
        measure(&format!("rain x{scale}, first frame"), rounds, |round| {
            let rain = Rain::new(symbols, noise).and_then(|mut rain| rain.draw(width, height, round as f32 / 30.0));
            rain.map_or(0, |image| image.pixels.len())
        });
        let mut rain = Rain::new(symbols, noise).ok_or("rain")?;
        measure(&format!("rain x{scale}, later frame"), rounds, |round| {
            rain.draw(width, height, round as f32 / 30.0).map_or(0, |image| image.pixels.len())
        });
        let canvas = Canvas { width: 330.0, height: 94.0, scale: scale as f32 };
        measure(&format!("button x{scale}, track"), rounds, |round| {
            let time = round as f32 / 60.0;
            draw_track(&Track { states: &states, color: [0.9; 3], canvas, time, caption: None })
                .map_or(0, |image| image.pixels.len())
        });
        measure(&format!("button x{scale}, grains"), rounds, |_| {
            draw_grains(&Dust { grains: &grains, background: 0.9, canvas, origin: [0.0; 2] })
                .map_or(0, |grains| grains.image.pixels.len())
        });
    }
    Ok(())
}
