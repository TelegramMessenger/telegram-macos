use loom_bridge::{LoomBridgeAnswer, bytes};
use telegram_images::{bitstream, heif, icns, pdf_image::PdfImageHeader, pdf_scan, picture_header, previews};

fn read_u8(rest: &mut &[u8]) -> Option<u8> {
    let (&byte, tail) = rest.split_first()?;
    *rest = tail;
    Some(byte)
}

fn read_u32(rest: &mut &[u8]) -> Option<u32> {
    let (head, tail) = rest.split_first_chunk::<4>()?;
    *rest = tail;
    Some(u32::from_le_bytes(*head))
}

fn read_i32(rest: &mut &[u8]) -> Option<i32> {
    let (head, tail) = rest.split_first_chunk::<4>()?;
    *rest = tail;
    Some(i32::from_le_bytes(*head))
}

fn read_str<'a>(rest: &mut &'a [u8]) -> Option<&'a str> {
    let len = usize::try_from(read_u32(rest)?).ok()?;
    let (head, tail) = rest.split_at_checked(len)?;
    *rest = tail;
    std::str::from_utf8(head).ok()
}

fn push_str(out: &mut Vec<u8>, s: &str) -> Option<()> {
    out.extend_from_slice(&u32::try_from(s.len()).ok()?.to_le_bytes());
    out.extend_from_slice(s.as_bytes());
    Some(())
}

fn run_wallpaper_op(mut input: &[u8]) -> Option<Vec<u8>> {
    match read_u8(&mut input)? {
        0 => {
            let directory = read_str(&mut input)?;
            let resource_id = read_str(&mut input)?;
            let settings_value = read_str(&mut input)?;
            let gift = read_str(&mut input)?;
            let color_count = read_u32(&mut input)?;
            let has_intensity = read_u8(&mut input)?;
            let intensity = if has_intensity == 1 { Some(read_i32(&mut input)?) } else if has_intensity == 0 { None } else { return None };
            if !input.is_empty() {
                return None;
            }
            let plan = previews::wallpaper_cache_plan(
                directory,
                resource_id,
                settings_value,
                (!gift.is_empty()).then_some(gift),
                color_count,
                intensity,
            );
            let mut out = Vec::new();
            out.push(u8::from(plan.is_pattern) | (u8::from(plan.apply_overlay) << 1));
            out.extend_from_slice(&plan.overlay_opacity.to_le_bytes());
            push_str(&mut out, &plan.light_path)?;
            push_str(&mut out, &plan.dark_path)?;
            Some(out)
        }
        1 => {
            let is_pattern = read_u8(&mut input)?;
            let floating = read_u8(&mut input)?;
            if !input.is_empty() || is_pattern > 1 || floating > 1 {
                return None;
            }
            Some(vec![previews::wallpaper_cache_format(is_pattern == 1, floating == 1) as u8])
        }
        _ => None,
    }
}

fn put_u64(out: &mut Vec<u8>, value: u64) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn put_i64(out: &mut Vec<u8>, value: i64) {
    out.extend_from_slice(&value.to_le_bytes());
}

pub fn file_header(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if id == 2 {
            return run_wallpaper_op(input);
        }
        if id != 0 {
            return None;
        }
        let header = picture_header::FileHeader::parse(input)?;
        let kind: u64 = match header.kind {
            picture_header::Kind::Jpeg => 0,
            picture_header::Kind::Png => 1,
            picture_header::Kind::Gif => 2,
            picture_header::Kind::WebP => 3,
        };
        let flags = kind
            | (u64::from(header.has_alpha) << 8)
            | (u64::from(header.is_animated) << 9)
            | (u64::from(header.end.is_some()) << 10);
        let exif = header.exif_blocks();
        let profiles = header.profile_blocks();
        let mut out = Vec::with_capacity(72 + 8 * (header.frame_durations.len() + exif.len() + profiles.len()));
        put_u64(&mut out, flags);
        put_i64(&mut out, header.width);
        put_i64(&mut out, header.height);
        put_i64(&mut out, header.orientation);
        put_i64(&mut out, header.largest_frame_bytes);
        put_u64(&mut out, header.end.unwrap_or(0) as u64);
        put_u64(&mut out, header.frame_durations.len() as u64);
        put_u64(&mut out, exif.len() as u64);
        put_u64(&mut out, profiles.len() as u64);
        for &duration in &header.frame_durations {
            put_u64(&mut out, duration.to_bits());
        }
        for &offset in exif {
            put_u64(&mut out, offset as u64);
        }
        for &offset in profiles {
            put_u64(&mut out, offset as u64);
        }
        Some(out)
    })
}

pub fn icns_elements(maximum_pixels: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let pictures = icns::pictures(input, i64::try_from(maximum_pixels).ok()?)?;
        let mut out = Vec::with_capacity(56 * pictures.len());
        for picture in pictures {
            put_i64(&mut out, picture.width);
            put_i64(&mut out, picture.height);
            put_u64(&mut out, picture.coding as u64 | (u64::from(picture.has_alpha) << 8));
            for range in [picture.payload, picture.mask] {
                put_u64(&mut out, range.start as u64);
                put_u64(&mut out, range.end as u64);
            }
        }
        Some(out)
    })
}

pub fn icns_representation(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(pixels) = usize::try_from(id) else {
        return false;
    };
    let Some(range) = icns::representation(input, pixels) else {
        return false;
    };
    if output.len() != 16 {
        return false;
    }
    output[0..8].copy_from_slice(&(range.start as u64).to_le_bytes());
    output[8..16].copy_from_slice(&(range.end as u64).to_le_bytes());
    true
}

pub fn icns_pixels(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let coding = match id & 0xff {
        0 => icns::Coding::PlainRgb,
        1 => icns::Coding::PackedRgb,
        2 => icns::Coding::PackedArgb,
        _ => return false,
    };
    let Ok(length) = usize::try_from(id >> 8) else { return false };
    let Some((payload, mask)) = input.split_at_checked(length) else { return false };
    icns::pixels(coding, payload, mask, output)
}

pub fn pdf_image_header(_id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 24 {
        return false;
    }
    let Some(header) = PdfImageHeader::parse(input) else {
        return false;
    };
    output[0..8].copy_from_slice(&header.width.to_le_bytes());
    output[8..16].copy_from_slice(&header.height.to_le_bytes());
    output[16..24].copy_from_slice(&header.bits_per_component.to_le_bytes());
    true
}

pub fn pdf_stream_scan(_id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let scan = pdf_scan::PdfStreamScan::parse(input)?;
        let names = scan.filter_names();
        let mut out = Vec::with_capacity(16 + 24 * scan.structures.len() + 8 * names.len());
        put_u64(&mut out, scan.structures.len() as u64);
        put_u64(&mut out, names.len() as u64);
        for structure in &scan.structures {
            let kind: u64 = match structure.filter {
                pdf_scan::Filter::None => 0,
                pdf_scan::Filter::Flate => 1,
                pdf_scan::Filter::Other => 2,
            };
            let flags = kind | (u64::from(structure.length.is_some()) << 8);
            put_u64(&mut out, structure.start as u64);
            put_u64(&mut out, flags);
            put_i64(&mut out, structure.length.unwrap_or(0));
        }
        for &name in names {
            put_u64(&mut out, name as u64);
        }
        Some(out)
    })
}

pub fn pdf_hides_filter(_id: u64, input: &[u8], _output: &mut [u8]) -> bool {
    pdf_scan::hides_filter(input)
}

pub fn heif_has_header(_id: u64, input: &[u8], _output: &mut [u8]) -> bool {
    heif::has_header(input)
}

fn put_layer(out: &mut Vec<u8>, picture: &heif::Picture, layer: &heif::Layer) {
    let codec: u64 = match layer.codec {
        heif::Codec::Hevc => 0,
        heif::Codec::Av1 => 1,
    };
    put_u64(out, codec);
    put_u64(out, layer.columns as u64);
    put_u64(out, layer.rows as u64);
    put_u64(out, layer.cell.0 as u64);
    put_u64(out, layer.cell.1 as u64);
    put_u64(out, layer.size.0 as u64);
    put_u64(out, layer.size.1 as u64);
    let color = &layer.color;
    let flags = u64::from(color.primaries.is_some())
        | (u64::from(color.matrix.is_some()) << 1)
        | (u64::from(color.is_full_range.is_some()) << 2)
        | (u64::from(color.is_full_range.unwrap_or(false)) << 3)
        | (u64::from(color.profile.is_some()) << 4);
    put_u64(out, flags);
    put_u64(out, color.primaries.unwrap_or(0));
    put_u64(out, color.matrix.unwrap_or(0));
    let (profile_start, profile_end) = color.profile.as_ref().map_or((0, 0), |r| (r.start, r.end));
    put_u64(out, profile_start as u64);
    put_u64(out, profile_end as u64);
    put_u64(out, layer.pictures.len() as u64);
    for coded in &layer.pictures {
        put_u64(out, coded.configuration.start as u64);
        put_u64(out, coded.configuration.end as u64);
        let extents = picture.extents(coded);
        put_u64(out, extents.len() as u64);
        for range in extents {
            put_u64(out, range.start as u64);
            put_u64(out, range.end as u64);
        }
    }
}

pub fn heif_parse(_id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let picture = heif::Picture::parse(input).ok()?;
        let kind: u64 = match picture.kind {
            "public.heic" => 0,
            "public.avif" => 1,
            "public.heif" => 2,
            _ => return None,
        };
        let mut out = Vec::with_capacity(256);
        put_u64(&mut out, kind);
        put_i64(&mut out, picture.width);
        put_i64(&mut out, picture.height);
        put_u64(&mut out, picture.orientation as u64);
        put_i64(&mut out, picture.area.x);
        put_i64(&mut out, picture.area.y);
        put_i64(&mut out, picture.area.width);
        put_i64(&mut out, picture.area.height);
        put_u64(&mut out, u64::from(picture.alpha.is_some()));
        put_layer(&mut out, &picture, &picture.colour);
        if let Some(alpha) = &picture.alpha {
            put_layer(&mut out, &picture, alpha);
        }
        Some(out)
    })
}

pub fn heif_bitstream(id: u64, input: &[u8], _output: &mut [u8]) -> bool {
    if id >> 63 != 0 {
        return bitstream::holds_one_picture(true, &[], input);
    }
    let Ok(split) = usize::try_from(id) else {
        return false;
    };
    let Some((configuration, data)) = input.split_at_checked(split) else {
        return false;
    };
    bitstream::holds_one_picture(false, configuration, data)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn is_done(answer: LoomBridgeAnswer) -> bool {
        let text = format!("{answer:?}");
        answer.state == 0
    }

    #[test]
    fn rejects_bad_buffers_and_empty_inputs() {
        assert!(!is_done(file_header(0, &[])));
        assert!(!is_done(heif_parse(0, &[])));
        let mut short = [0u8; 4];
        assert!(!icns_representation(16, b"icns", &mut short));
        assert!(!icns_pixels(3, &[], &mut short));
        assert!(!icns_pixels(5 << 8, &[0; 4], &mut short));
        assert!(icns_pixels(4 << 8, &[0, 255, 128, 0, 128], &mut short));
        assert_eq!(short, [128, 64, 0, 128]);
        assert!(!pdf_image_header(0, &[], &mut short));
        assert!(!heif_bitstream(10, b"abc", &mut []));
    }

    #[test]
    fn roundtrips_gif_pdf_and_icns() {
        let gif = b"GIF89a\x04\x00\x05\x00";
        assert!(is_done(file_header(0, gif)));
        assert!(is_done(file_header(2, &[1, 1, 0])));
        assert!(!is_done(file_header(99, &[])));

        assert!(pdf_hides_filter(0, b"aFilteXb", &mut []));
        assert!(!pdf_hides_filter(0, b"aFilterb", &mut []));

        let pdf = b"1 0 obj\n<< /Length 3 /Filter /FlateDecode >>\nstream\nabc\nendstream\nendobj\n";
        assert!(is_done(pdf_stream_scan(0, pdf)));

        let mut icns_file = Vec::new();
        icns_file.extend_from_slice(b"icns\x00\x00\x00\x12icp4\x00\x00\x00\x0aAB");
        assert!(!is_done(icns_elements(1 << 24, &icns_file)));
        let plain = [&b"icns\0\0\x04\x10is32\0\0\x04\x08"[..], &[0; 1024]].concat();
        assert!(is_done(icns_elements(1 << 24, &plain)));
        assert!(!is_done(icns_elements(1 << 24, &plain[..1039])));
        let mut range = [0u8; 16];
        assert!(icns_representation(16, &icns_file, &mut range));
        assert_eq!(u64::from_le_bytes(range[0..8].try_into().unwrap()), 16);
        assert_eq!(u64::from_le_bytes(range[8..16].try_into().unwrap()), 18);
    }
}
