use super::cases::Case;
use telegram_svg::Error;
use telegram_svg::color::{ColorPicture, Image};

pub fn image(case: &Case) -> Option<Result<Image, Error>> {
    let picture = ColorPicture::read(case.data.clone()).ok()?;
    Some(match case.limits {
        None => picture.image(case.scale),
        Some(limits) => picture.image_within(case.scale, limits),
    })
}

pub fn answer(image: &Option<Result<Image, Error>>) -> Vec<u8> {
    match image {
        None => vec![0],
        Some(Err(_)) => vec![1],
        Some(Ok(image)) => {
            let mut result = vec![2];
            result.extend([image.width, image.height].iter().flat_map(|side| (*side as u32).to_le_bytes()));
            result.extend(&image.pixels);
            result
        }
    }
}
