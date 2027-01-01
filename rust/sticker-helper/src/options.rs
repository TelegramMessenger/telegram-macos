use telegram_document_records::json::Json;
use telegram_sticker_colors::Options;

/// The options of an open request, as `JSONEncoder` writes them.
pub(crate) fn read(bytes: &[u8]) -> Option<Options> {
    let (mut fitz, mut color, mut output) = (None, None, None);
    Json::read(bytes, |json| {
        json.object(|json, key| match key {
            "fitzModifier" => json.field(&mut fitz, |json| json.nullable(Json::number)),
            "color" => json.field(&mut color, |json| {
                json.nullable(|json| {
                    let mut values = Vec::new();
                    json.array(|json| {
                        (values.len() < 3).then_some(())?;
                        values.push(json.number()?);
                        Some(())
                    })?;
                    <[f64; 3]>::try_from(values).ok()
                })
            }),
            "maximumOutputSize" => json.field(&mut output, Json::number),
            _ => json.skip(),
        })
    })?;
    let whole = |value: f64| (value.fract() == 0.0).then_some(value);
    let fitz_modifier = match fitz.flatten() {
        Some(value) => Some(whole(value)? as i32),
        None => None,
    };
    let maximum_output_size = whole(output?)? as usize;
    let options = Options { fitz_modifier, color: color.flatten(), maximum_output_size };
    options.is_valid().then_some(options)
}
