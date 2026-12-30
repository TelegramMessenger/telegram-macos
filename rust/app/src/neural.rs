use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::{array, slice, sync::Mutex};
use telegram_neural_motion::{
    ChatNeuralCloud, ChatNeuralFrame, ChatNeuralMask, NeuralMosaic, NeuralPixels, NeuralRaster,
    Rect, Size,
};

type Cloud = Mutex<Box<ChatNeuralCloud>>;

#[derive(Default)]
struct Painter {
    frame: ChatNeuralFrame,
    raster: NeuralRaster,
    mosaic: NeuralMosaic,
    pixels: Vec<u8>,
}

fn numbers<const N: usize>(input: &[u8]) -> Option<([f64; N], &[u8])> {
    let (head, rest) = input.split_at_checked(N * 8)?;
    let head = head.as_chunks().0;
    Some((
        array::from_fn(|index| f64::from_le_bytes(head[index])),
        rest,
    ))
}

fn only<const N: usize>(input: &[u8]) -> Option<[f64; N]> {
    let (numbers, rest) = numbers(input)?;
    rest.is_empty().then_some(numbers)
}

fn write(numbers: &[f64], output: &mut [u8]) -> bool {
    let places = output.chunks_exact_mut(8).zip(numbers);
    places.for_each(|(place, number)| place.copy_from_slice(&number.to_le_bytes()));
    output.len() == numbers.len() * 8
}

fn floats<const N: usize>(input: &[u8]) -> impl Iterator<Item = [f32; N]> {
    let rows = input.chunks_exact(N * 4).map(|row| row.as_chunks().0);
    rows.map(|row| array::from_fn(|index| f32::from_le_bytes(row[index])))
}

fn pack(frame: &ChatNeuralFrame) -> Option<Vec<u8>> {
    let sections: [&[[f32; 4]]; 13] = [
        &frame.particles,
        &frame.segments,
        &frame.segment_info,
        &frame.rings,
        &frame.ring_info,
        &frame.glints,
        &frame.glint_info,
        &frame.sprites,
        slice::from_ref(&frame.core),
        slice::from_ref(&frame.disk),
        slice::from_ref(&frame.mark),
        slice::from_ref(&frame.flare),
        &[[frame.bound, 0.0, 0.0, 0.0]],
    ];
    let rows: usize = sections.iter().map(|section| section.len()).sum();
    let mut packed = Vec::with_capacity(52 + rows * 16);
    for section in sections {
        packed.extend(u32::try_from(section.len()).ok()?.to_le_bytes());
    }
    for row in sections.into_iter().flatten() {
        packed.extend_from_slice(row.map(f32::to_le_bytes).as_flattened());
    }
    Some(packed)
}

fn unpack(input: &[u8], frame: &mut ChatNeuralFrame) -> Option<()> {
    let (counts, mut rest) = input.split_first_chunk::<52>()?;
    let mut counts = counts.as_chunks().0.iter();
    let mut section = || {
        let count = u32::from_le_bytes(*counts.next()?) as usize;
        let (rows, others) = rest.split_at_checked(count.checked_mul(16)?)?;
        rest = others;
        Some(floats::<4>(rows))
    };
    for list in [
        &mut frame.particles,
        &mut frame.segments,
        &mut frame.segment_info,
        &mut frame.rings,
        &mut frame.ring_info,
        &mut frame.glints,
        &mut frame.glint_info,
        &mut frame.sprites,
    ] {
        list.clear();
        list.extend(section()?);
    }
    let mut row = || Some(section()?.next().unwrap_or_default());
    frame.core = row()?;
    frame.disk = row()?;
    frame.mark = row()?;
    frame.flare = row()?;
    frame.bound = row()?[0];
    rest.is_empty().then_some(())
}

fn set(cloud: &mut ChatNeuralCloud, [quiet, side, reach, x, y]: [f64; 5]) {
    let known = |value: f64| (!value.is_nan()).then_some(value as f32);
    cloud.quiet = quiet != 0.0;
    cloud.side = known(side);
    cloud.reach = known(reach);
    cloud.anchor = known(x).zip(known(y)).map(|(x, y)| [x, y]);
}

fn cloud(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    let make = || {
        Some(match id {
            0 => Box::new(ChatNeuralCloud::new(u64::from_le_bytes(input.try_into().ok()?))),
            _ => find::<Cloud>(id)?.lock().ok()?.clone(),
        })
    };
    keep(|_| 0, || make().map(Mutex::new))
}

fn change(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let change = || {
        let [
            quiet,
            side,
            reach,
            left,
            top,
            change,
            time,
            width,
            height,
            x,
            y,
        ] = only(input)?;
        let kept = find::<Cloud>(id)?;
        let mut cloud = kept.lock().ok()?;
        set(&mut cloud, [quiet, side, reach, left, top]);
        let (size, point) = (Size::new(width, height), [x as f32, y as f32]);
        let mut answer = f64::NAN;
        match change as u8 {
            0 => cloud.step(time, size),
            1 => cloud.excite(time),
            2 => cloud.begin_morph(time, point[0]),
            3 => answer = cloud.grab(point, time, size).into(),
            4 => answer = cloud.drag(point, size).map_or(f64::NAN, f64::from),
            5 => cloud.calm(),
            6 => cloud.release(time),
            _ => return None,
        }
        Some([
            cloud.bursts() as f64,
            cloud.tears() as f64,
            cloud.landings() as f64,
            cloud.engaged().into(),
            cloud.resting().into(),
            answer,
        ])
    };
    change().is_some_and(|state| write(&state, output))
}

fn frame(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let [quiet, side, reach, left, top, time, width, height] = only(input)?;
        let kept = find::<Cloud>(id)?;
        let mut cloud = kept.lock().ok()?;
        set(&mut cloud, [quiet, side, reach, left, top]);
        pack(&cloud.frame(time, Size::new(width, height)))
    })
}

fn mask(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    let make = || {
        let ([width, height, x, y, across, down, columns, rows], coverage) = numbers(input)?;
        let target = Rect::new(x, y, across, down);
        let [w, h, columns, rows] = [width, height, columns, rows].map(|side| side as usize);
        if target == Rect::new(0.0, 0.0, width, height) && (w, h) == (columns, rows) {
            return ChatNeuralMask::new(w, h, coverage.to_vec());
        }
        ChatNeuralMask::from_coverage(coverage, w, h, target, columns, rows)
    };
    keep(|_| 0, make)
}

fn sample(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    find::<ChatNeuralMask>(id)
        .zip(only(input))
        .is_some_and(|(mask, [x, y])| write(&[mask.sample(x as f32, y as f32).into()], output))
}

fn homes(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let [width, height, radius, cell] = only(input)?;
        let homes = NeuralMosaic::homes(Size::new(width, height), radius as f32, cell as f32);
        Some(
            homes
                .iter()
                .flatten()
                .flat_map(|side| side.to_le_bytes())
                .collect(),
        )
    })
}

fn painter(_: u64, _: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || Some(Mutex::new(Painter::default())))
}

fn source(id: u64, input: &[u8], _: &mut [u8]) -> bool {
    let picture = numbers(input).and_then(|([width, height], bytes)| {
        NeuralPixels::new(bytes.to_vec(), width as usize, height as usize)
    });
    let is_known = picture.is_some() || input.is_empty();
    let replace = |painter: &mut Painter| {
        painter.mosaic.set_source(picture);
        Some(())
    };
    is_known && paint(id, replace).is_some()
}

fn paint<T>(id: u64, work: impl FnOnce(&mut Painter) -> Option<T>) -> Option<T> {
    work(&mut *find::<Mutex<Painter>>(id)?.lock().ok()?)
}

fn raster(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let picture = paint(id, |painter| {
        let ([width, height, scale, r, g, b, a, sr, sg, sb, sa, mask], frame) = numbers(input)?;
        unpack(frame, &mut painter.frame)?;
        let mask = match mask as u64 {
            0 => None,
            mask => Some(find::<ChatNeuralMask>(mask)?),
        };
        let (sides, rect, is_srgb) = painter.raster.render_into(
            &painter.frame,
            [r, g, b, a].map(|value| value as f32),
            [sr, sg, sb, sa].map(|value| value as f32),
            Size::new(width, height),
            scale,
            mask.as_deref(),
            &mut painter.pixels,
        );
        let (width, height) = sides.unwrap_or_default();
        Some([
            width as f64,
            height as f64,
            is_srgb.into(),
            rect.x,
            rect.y,
            rect.width,
            rect.height,
        ])
    });
    picture.is_some_and(|picture| write(&picture, output))
}

fn mosaic(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let picture = paint(id, |painter| {
        let (
            [
                width,
                height,
                scale,
                time,
                settling,
                x,
                y,
                radius,
                cell,
                homes,
            ],
            rest,
        ) = numbers(input)?;
        let (homes, frame) = rest.split_at_checked((homes as usize).checked_mul(8)?)?;
        unpack(frame, &mut painter.frame)?;
        painter.mosaic.render_into(
            &painter.frame,
            &floats(homes).collect::<Vec<_>>(),
            time as f32,
            settling as f32,
            [x as f32, y as f32],
            radius as f32,
            cell as f32,
            Size::new(width, height),
            scale,
            &mut painter.pixels,
        )
    });
    picture.is_some_and(|(width, height)| write(&[width as f64, height as f64], output))
}

fn pixels(id: u64, _: &[u8], output: &mut [u8]) -> bool {
    let copy = |painter: &mut Painter| {
        let is_whole = painter.pixels.len() == output.len();
        is_whole.then(|| output.copy_from_slice(&painter.pixels))
    };
    paint(id, copy).is_some()
}

loom_bridge::border! {
    answer telegram_neural_cloud = cloud;
    answer telegram_neural_frame = frame;
    answer telegram_neural_mask = mask;
    answer telegram_neural_homes = homes;
    answer telegram_neural_painter = painter;
}

loom_bridge::border! {
    fill telegram_neural_change = change;
    fill telegram_neural_sample = sample;
    fill telegram_neural_source = source;
    fill telegram_neural_raster = raster;
    fill telegram_neural_mosaic = mosaic;
    fill telegram_neural_pixels = pixels;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn packed(numbers: &[f64]) -> Vec<u8> {
        numbers
            .iter()
            .flat_map(|value| value.to_le_bytes())
            .collect()
    }

    fn filled(count: usize, work: impl Fn(&mut [u8]) -> bool) -> Option<Vec<u8>> {
        let mut output = vec![0; count];
        work(&mut output).then_some(output)
    }

    fn kept(answer: LoomBridgeAnswer) -> u64 {
        let text = format!("{answer:?}");
        assert!(answer.state == 0, "{text}");
        let id = text.split(&[' ', ',']).nth(3);
        id.and_then(|id| id.parse().ok()).unwrap()
    }

    #[test]
    fn a_frame_keeps_its_numbers_and_every_other_length_is_refused() {
        let mut cloud = ChatNeuralCloud::new(7);
        cloud.excite(0.0);
        (0..40).for_each(|step| cloud.step(f64::from(step) / 60.0, Size::new(62.0, 62.0)));
        let frame = cloud.frame(0.66, Size::new(62.0, 62.0));
        assert!(!frame.segments.is_empty() && !frame.rings.is_empty());
        let (packed, mut seen) = (pack(&frame).unwrap(), ChatNeuralFrame::default());
        assert_eq!(unpack(&packed, &mut seen), Some(()));
        assert_eq!(seen, frame);
        for length in 0..packed.len() {
            assert_eq!(unpack(&packed[..length], &mut seen), None);
        }
        assert_eq!(unpack(&[&packed[..], &[0]].concat(), &mut seen), None);
        assert_eq!(unpack(&[255; 52], &mut seen), None);
    }

    #[test]
    fn a_wrong_input_is_refused() {
        let id = kept(cloud(0, &1u64.to_le_bytes()));
        let step = [
            0.0,
            f64::NAN,
            f64::NAN,
            f64::NAN,
            f64::NAN,
            0.0,
            1.0,
            62.0,
            62.0,
            0.0,
            0.0,
        ];
        assert!(filled(48, |output| change(id, &packed(&step), output)).is_some());
        assert!(filled(47, |output| change(id, &packed(&step), output)).is_none());
        let mut unknown = step;
        unknown[5] = 7.0;
        assert!(filled(48, |output| change(id, &packed(&unknown), output)).is_none());
        assert!(filled(48, |output| change(id, &packed(&step[1..]), output)).is_none());
        assert!(filled(48, |output| change(id + 1_000, &packed(&step), output)).is_none());
        let empty = pack(&ChatNeuralFrame::default()).unwrap();
        let sides = [24.0, 24.0, 1.0];
        let tint = [1.0; 8];
        let ask = |numbers: &[f64], frame: &[u8]| [&packed(numbers), frame].concat();
        let painter = kept(painter(0, &[]));
        let whole = ask(&[&sides[..], &tint, &[0.0]].concat(), &empty);
        assert!(filled(56, |output| raster(painter, &whole, output)).is_some());
        assert!(filled(24 * 24 * 4, |output| pixels(painter, &[], output)).is_some());
        assert!(filled(24 * 24 * 4 - 1, |output| pixels(painter, &[], output)).is_none());
        assert!(filled(56, |output| raster(id, &whole, output)).is_none());
        for length in 0..whole.len() {
            assert!(filled(56, |output| raster(painter, &whole[..length], output)).is_none());
        }
        let lost = ask(&[&sides[..], &tint, &[id as f64]].concat(), &empty);
        assert!(filled(56, |output| raster(painter, &lost, output)).is_none());
        for homes in [f64::NAN, -1.0, 1.0, 1e30] {
            let numbers = [&sides[..], &[0.0, 0.0, 12.0, 12.0, 10.0, 2.0, homes]].concat();
            assert!(filled(16, |output| mosaic(painter, &ask(&numbers, &empty), output)).is_none());
        }
        assert!(!source(painter, &packed(&[2.0, 2.0]), &mut []));
        assert!(source(painter, &ask(&[2.0, 1.0], &[0; 8]), &mut []));
        assert!(source(painter, &[], &mut []));
    }
}
