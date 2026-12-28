pub fn story_image_histograms(premultiplied_rgba: &[u8]) -> Option<[[u16; 48]; 4]> {
    let pixels: &[u8; 64 * 64 * 4] = premultiplied_rgba.try_into().ok()?;
    let mut bins = [[0; 48]; 4];
    let [luma_bins, red_bins, green_bins, blue_bins] = &mut bins;

    for &[red, green, blue, _] in pixels.as_chunks::<4>().0 {
        let (red, green, blue) = (usize::from(red), usize::from(green), usize::from(blue));
        let luma = red * 21 + green * 72 + blue * 7;
        luma_bins[luma * 48 / 25600] += 1;
        red_bins[red * 48 / 256] += 1;
        green_bins[green * 48 / 256] += 1;
        blue_bins[blue * 48 / 256] += 1;
    }
    Some(bins)
}
