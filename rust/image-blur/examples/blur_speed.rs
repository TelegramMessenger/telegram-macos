use std::error::Error;
use std::time::Instant;
use telegram_image_blur::Plan;

fn main() -> Result<(), Box<dyn Error>> {
    let numbers: Vec<usize> = std::env::args().skip(1).map(|number| number.parse()).collect::<Result<_, _>>()?;
    let [width, height, radius, iterations, rounds] = numbers[..] else { return Err("five numbers".into()) };
    let mut state = 88_172_645_463_325_252u64;
    let source: Vec<u8> = (0..width * height * 4)
        .map(|_| {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            (state >> 24) as u8
        })
        .collect();
    let plan = Plan::new(radius as f64, iterations as i64).ok_or("plan")?;
    let (mut times, mut pixels) = (Vec::new(), source.clone());
    for _ in 0..rounds {
        pixels.copy_from_slice(&source);
        let start = Instant::now();
        assert!(plan.apply(&mut pixels, width, height, width * 4));
        times.push(start.elapsed().as_micros());
    }
    times.sort();
    let hash = pixels
        .iter()
        .fold(0xcbf2_9ce4_8422_2325u64, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3));
    println!(
        "blur {width}x{height} r{radius} x{iterations} min {} median {} worst {} us hash {hash:x}",
        times[0],
        times[rounds / 2],
        times[rounds - 1]
    );
    Ok(())
}
