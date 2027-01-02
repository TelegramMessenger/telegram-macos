use telegram_svg::color::ColorPicture;

fn colors(size: [usize; 2], scale: f64, filter: &str, body: &str) -> Vec<String> {
    let [width, height] = size;
    let text = format!(
        "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 {width} {height}'>\
        <filter id='f' x='0' y='0' width='1' height='1' color-interpolation-filters='sRGB'>{filter}</filter>{body}</svg>"
    );
    let image = ColorPicture::read(text.into_bytes()).unwrap().with_readers(None, None).unwrap().image(scale).unwrap();
    let color = |pixel: &[u8]| format!("{:02x}{:02x}{:02x}{:02x}", pixel[2], pixel[1], pixel[0], pixel[3]);
    let row = |row: &[u8]| row.chunks_exact(4).map(color).collect::<Vec<_>>().join(" ");
    image.pixels.chunks_exact(image.width * 4).map(row).collect()
}

#[test]
fn noise_has_the_values_of_the_reference_code() {
    let drawn = |size: [usize; 2], scale: f64, noise: &str| {
        let body = format!("<rect width='{}' height='{}' filter='url(#f)'/>", size[0], size[1]);
        colors(size, scale, &format!("<feTurbulence {noise}/>"), &body)
    };
    let turbulence = [
        "00000000 01050216 00050312 00000001",
        "05020320 04050017 03080316 0710033c",
        "08010223 01020009 0a24084d 0a2e0b6c",
    ];
    assert_eq!(drawn([4, 3], 1.0, "baseFrequency='.3 .2'"), turbulence);
    let fractal = [
        "40404080 76668cbc 615775a9 4a44478e",
        "26162144 633b7d9c 735382b0 67555aa0",
        "2615254a 32274c63 5237809b 5a4d65a4",
    ];
    assert_eq!(drawn([4, 3], 1.0, "type='fractalNoise' baseFrequency='.3 .2' numOctaves='3' seed='7'"), fractal);
    let stitched = [
        "00000000 1005064e 0d060c36 0708032b 10020d57 00000000",
        "00000000 0d0a0d54 0c0c0543 0d131242 1b030b41 08050528",
        "00000000 0e040844 0c0f114e 120a053f 10050b43 08050528",
    ];
    let noise = "x='1' width='5' baseFrequency='.3 .4' numOctaves='2' seed='-20.5' stitchTiles='stitch'";
    assert_eq!(drawn([6, 3], 1.0, noise), stitched);
    for nothing in ["", "baseFrequency='.3 -.2'", "baseFrequency='.3' numOctaves='0'"] {
        assert_eq!(drawn([2, 1], 1.0, nothing), ["00000000 00000000"], "{nothing}");
    }
}

#[test]
fn noise_follows_the_shape_and_its_scale() {
    let noise = "<feTurbulence type='fractalNoise' baseFrequency='.3 .2'/>";
    let whole = ["40404080 453c4587 48364c8b 4831518b", "4b494089 4f43448e 4f39498e 4c304c89"];
    let body = "<rect width='2' height='1' filter='url(#f)'/>";
    assert_eq!(colors([2, 1], 2.0, noise, body), whole);
    let inside = format!("{noise}<feComposite in2='SourceGraphic' operator='in'/>");
    let body = "<path d='M0 0H2V.5H.5V1H0z' filter='url(#f)'/>";
    assert_eq!(colors([2, 1], 2.0, &inside, body), [whole[0], "4b494089 00000000 00000000 00000000"]);
}
