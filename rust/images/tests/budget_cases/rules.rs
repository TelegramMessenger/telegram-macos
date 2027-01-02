use super::*;
use telegram_images::pdf_budget::{MAXIMUM_BYTES, MAXIMUM_OBJECTS};

const INPUT: i64 = 1000;
const INFLATED: Measured = Measured { length: 100, consumed: 3, complete: true };

type Entries<'a> = Vec<(&'a str, Value)>;

fn name(text: &str) -> Value {
    Value::Name(text.as_bytes().to_vec())
}

impl Objects {
    fn dictionary(&mut self, entries: Entries) -> Value {
        self.dictionaries.push(entries.into_iter().map(|(key, value)| (key.to_owned(), value)).collect());
        Value::Dictionary(object(self.dictionaries.len() - 1))
    }

    fn array(&mut self, values: Vec<Value>) -> Value {
        self.arrays.push(values);
        Value::Array(object(self.arrays.len() - 1))
    }

    fn names(&mut self, names: &[&str]) -> Value {
        self.array(names.iter().map(|text| name(text)).collect())
    }

    fn stream(&mut self, entries: Entries) -> Value {
        self.picture(entries, None)
    }

    fn picture(&mut self, entries: Entries, header: Option<&[u8]>) -> Value {
        self.dictionary(entries);
        let image_content = header.map(<[u8]>::to_vec);
        self.streams.push(Stream { dictionary: Some(self.dictionaries.len() - 1), image_content });
        Value::Stream(object(self.streams.len() - 1))
    }
}

fn image<'a>(width: i64, height: i64, entries: Entries<'a>) -> Entries<'a> {
    let size = [("Subtype", name("Image")), ("Width", Value::Integer(width)), ("Height", Value::Integer(height))];
    size.into_iter().chain(entries).collect()
}

fn page_bytes(objects: &Objects, page: &Value) -> Result<i64, Refusal> {
    charged(objects, page, &HashMap::new(), INFLATED)
}

fn charged(
    objects: &Objects,
    page: &Value,
    encoded: &HashMap<usize, Vec<u8>>,
    inflated: Measured,
) -> Result<i64, Refusal> {
    let mut set = WorkingSet::new(MAXIMUM_BYTES, |_| true);
    let mut reader =
        Reader { objects, encoded, content: Vec::new(), inflated: Some(inflated), missing_is_listed_as_null: true };
    let page = reader.counted(page);
    reader.run(&mut PdfBudget::new(INPUT), &mut set, Message::Page(page)).map(|()| set.bytes())
}

fn page(build: impl FnOnce(&mut Objects) -> Entries<'static>) -> Result<i64, Refusal> {
    let mut objects = Objects::default();
    let entries = build(&mut objects);
    let page = objects.dictionary(entries);
    page_bytes(&objects, &page)
}

fn stream(build: impl FnOnce(&mut Objects) -> Entries<'static>) -> Result<i64, Refusal> {
    page(|objects| {
        let entries = build(objects);
        vec![("X", objects.stream(entries))]
    })
}

fn nested(
    depth: usize,
    wrap: impl Fn(&mut Objects, Value) -> Value,
    core: Value,
) -> impl FnOnce(&mut Objects) -> Value {
    move |objects| (0..depth).fold(core, |value, _| wrap(objects, value))
}

#[test]
fn depth_and_object_limits() {
    let dictionaries = |depth: usize| {
        let mut objects = Objects::default();
        let inner = objects.dictionary(Vec::new());
        let page = nested(depth, |objects, value| objects.dictionary(vec![("N", value)]), inner)(&mut objects);
        page_bytes(&objects, &page)
    };
    assert_eq!(dictionaries(64), Ok(0));
    assert_eq!(dictionaries(65), Err(Refusal::Limit));
    let wide = |count| page(|objects| vec![("L", objects.array(vec![Value::Null; count]))]);
    assert_eq!(wide(16383), Ok(0));
    assert_eq!(wide(16384), Err(Refusal::Limit));
    let lists = |depth: usize| {
        page(|objects| {
            let inner = objects.array(Vec::new());
            vec![("L", nested(depth - 1, |objects, value| objects.array(vec![value]), inner)(objects))]
        })
    };
    assert_eq!(lists(64), Ok(0));
    assert_eq!(lists(65), Err(Refusal::Limit));
    let tail = |count: usize| {
        page(|objects| {
            let mut values = vec![objects.array(vec![Value::Null; 2])];
            values.resize(count + 1, Value::Null);
            vec![("L", objects.array(values))]
        })
    };
    assert_eq!(tail(16380), Ok(0));
    assert_eq!(tail(16381), Err(Refusal::Limit));
    let entries = |count| page(|_| vec![("K", Value::Integer(1)); count]);
    assert_eq!(entries(MAXIMUM_OBJECTS), Ok(0));
    assert_eq!(entries(MAXIMUM_OBJECTS + 1), Err(Refusal::Limit));
}

#[test]
fn missing_objects_reject_the_page_unless_a_key_may_be_null() {
    assert_eq!(page(|_| vec![("A", Value::Absent)]), Err(Refusal::Limit));
    for value in [Value::Absent, Value::Missing, Value::Unreadable] {
        let listed = page(|objects| vec![("A", objects.array(vec![Value::Integer(1), value]))]);
        assert_eq!(listed, Err(Refusal::Limit));
    }
    assert_eq!(stream(|_| vec![("Filter", Value::Unreadable)]), Err(Refusal::Limit));
    assert_eq!(stream(|objects| vec![("F", objects.array(vec![Value::Unreadable]))]), Err(Refusal::Limit));
    for parameters in [Value::Null, Value::Missing] {
        let charge = stream(|_| vec![("Filter", name("RL")), ("DecodeParms", parameters)]);
        assert_eq!(charge, Ok(INPUT * 128 * 2));
    }
    for key in ["DecodeParms", "DP"] {
        let charge = stream(|_| vec![("Filter", name("RL")), (key, Value::Unreadable)]);
        assert_eq!(charge, Err(Refusal::Limit), "{key}");
    }
    let listed =
        |objects: &mut Objects| vec![("Filter", name("RL")), ("DecodeParms", objects.array(vec![Value::Unreadable]))];
    assert_eq!(stream(listed), Err(Refusal::Limit));
    let plain =
        [("A", Value::Other), ("B", name("b")), ("C", Value::Other), ("D", Value::Boolean(true)), ("E", Value::Null)];
    assert_eq!(page(|_| plain.to_vec()), Ok(0));
}

#[test]
fn cycles_end_and_shared_images_are_charged_once() {
    let mut objects = Objects::default();
    let page = objects.dictionary(Vec::new());
    let shared = objects.stream(image(4, 2, Vec::new()));
    let other = objects.stream(image(4, 2, Vec::new()));
    let list = objects.array(vec![shared.clone(), other]);
    objects.dictionaries[0] =
        [("Self", page.clone()), ("A", shared), ("B", list)].map(|(key, value)| (key.to_owned(), value)).to_vec();
    assert_eq!(page_bytes(&objects, &page), Ok(2 * (4 * 2 * 8 + INPUT * 2)));
}

#[test]
fn resources_of_every_parent_are_charged() {
    let inherited = page(|objects| {
        let resources = |objects: &mut Objects, side| {
            let picture = objects.stream(image(side, side, Vec::new()));
            objects.dictionary(vec![("X", picture)])
        };
        let far = vec![("Resources", resources(objects, 9))];
        let far = objects.dictionary(far);
        let near = vec![("Resources", resources(objects, 2)), ("Parent", far)];
        let near = objects.dictionary(near);
        vec![("Parent", objects.dictionary(vec![("Parent", near)]))]
    });
    assert_eq!(inherited, Ok((2 * 2 + 9 * 9) * 8 + INPUT * 4));
    let mut objects = Objects::default();
    let around = objects.dictionary(Vec::new());
    let page = objects.dictionary(vec![("Parent", around)]);
    objects.dictionaries[0].push(("Parent".to_owned(), page.clone()));
    assert_eq!(page_bytes(&objects, &page), Ok(0));
    let chain = |count: usize| {
        let mut objects = Objects::default();
        let top = objects.dictionary(Vec::new());
        let page = nested(count, |objects, value| objects.dictionary(vec![("Parent", value)]), top)(&mut objects);
        page_bytes(&objects, &page)
    };
    assert_eq!(chain(63), Ok(0));
    assert_eq!(chain(64), Err(Refusal::Limit));
}

#[test]
fn image_geometry_is_required_and_bounded() {
    let short =
        [("Subtype", name("Image")), ("W", Value::Integer(3)), ("H", Value::Integer(5)), ("BPC", Value::Integer(17))];
    assert_eq!(stream(|_| short.to_vec()), Ok(3 * 5 * 24 + INPUT * 2));
    assert_eq!(stream(|_| vec![("Subtype", name("Image")), ("Height", Value::Integer(5))]), Err(Refusal::Limit));
    for (width, height) in [(0, 1), (1, 0), (65537, 1), (1, 65537), (8192, 8192)] {
        assert_eq!(stream(|_| image(width, height, Vec::new())), Err(Refusal::Limit), "{width} {height}");
    }
    for depth in [0, 33] {
        let charge = stream(|_| image(1, 1, vec![("BitsPerComponent", Value::Integer(depth))]));
        assert_eq!(charge, Err(Refusal::Limit), "{depth}");
    }
    for bad in [Value::Null, Value::Other, Value::Unreadable] {
        let (three, five) = (Value::Integer(3), Value::Integer(5));
        let width =
            [("Subtype", name("Image")), ("Width", bad.clone()), ("W", three.clone()), ("Height", five.clone())];
        assert_eq!(stream(|_| width.to_vec()), Err(Refusal::Limit), "Width {bad:?}");
        let height = [("Subtype", name("Image")), ("Width", three), ("Height", bad.clone()), ("H", five)];
        assert_eq!(stream(|_| height.to_vec()), Err(Refusal::Limit), "Height {bad:?}");
        let depth = image(1, 1, vec![("BitsPerComponent", bad.clone()), ("BPC", Value::Integer(8))]);
        assert_eq!(stream(|_| depth), Err(Refusal::Limit), "BitsPerComponent {bad:?}");
    }
}

#[test]
fn filters_multiply_the_encoded_size() {
    type Build = fn(&mut Objects) -> Entries<'static>;
    let cases: [(Build, i64); 9] = [
        (|_| Vec::new(), 1),
        (|_| vec![("Filter", name("ASCIIHexDecode"))], 1),
        (|_| vec![("Filter", name("RL"))], 128),
        (|_| vec![("F", name("LZW"))], 4096),
        (|_| vec![("Filter", name("A85")), ("F", name("LZW"))], 1),
        (|objects| vec![("Filter", objects.names(&["LZW"])), ("F", name("A85"))], 4096),
        (|objects| vec![("Filter", objects.names(&["AHx", "RunLengthDecode"]))], 128),
        (|objects| vec![("F", objects.names(&["LZWDecode"]))], 4096),
        (|objects| vec![("Filter", objects.names(&[]))], 1),
    ];
    for (index, (entries, factor)) in cases.into_iter().enumerate() {
        assert_eq!(stream(entries), Ok(INPUT * factor * 2), "{index}");
    }
    let rejected: [fn(&mut Objects) -> Value; 8] = [
        |_| name("Crypt"),
        |_| name("DCTDecode"),
        |_| name("CCF"),
        |_| Value::Null,
        |_| Value::Other,
        |objects| objects.names(&["LZW", "LZW"]),
        |objects| objects.array(vec![Value::Integer(1)]),
        |objects| objects.names(&["AHx"; 9]),
    ];
    for (index, filter) in rejected.into_iter().enumerate() {
        assert_eq!(stream(|objects| vec![("Filter", filter(objects))]), Err(Refusal::Limit), "{index}");
        let shadowed = stream(|objects| vec![("Filter", filter(objects)), ("F", name("AHx"))]);
        assert_eq!(shadowed, Err(Refusal::Limit), "shadowed {index}");
    }
}

#[test]
fn known_flate_streams_are_charged_their_measured_size() {
    let charge = |filters: Option<&[&str]>, data: Option<&str>, inflated: Measured| {
        let mut objects = Objects::default();
        let filter = filters.map_or(name("FlateDecode"), |filters| objects.names(filters));
        let flate = objects.stream(vec![("Filter", filter)]);
        let page = objects.dictionary(vec![("X", flate)]);
        let encoded = data.map(|data| (0, data.as_bytes().to_vec())).into_iter().collect();
        charged(&objects, &page, &encoded, inflated)
    };
    assert_eq!(charge(None, None, INFLATED), Ok(INPUT * 1032 * 2));
    assert_eq!(charge(None, Some("abcde"), INFLATED), Ok((100 + 2 * 1032) * 2));
    assert_eq!(charge(None, Some("abcde"), Measured { complete: false, ..INFLATED }), Ok(5 * 1032 * 2));
    assert_eq!(charge(None, Some("FilteX"), INFLATED), Ok(6 * 1032 * 2));
    assert_eq!(charge(Some(&["AHx", "Fl"]), Some("abcde"), INFLATED), Ok(5 * 1032 * 2));
    assert_eq!(charge(None, Some("abcde"), Measured { length: i64::MAX, ..INFLATED }), Err(Refusal::Limit));
}

#[test]
fn predictor_rows_are_bounded() {
    const ROW: [(&str, i64); 3] = [("Predictor", 12), ("Columns", 100), ("Colors", 3)];
    let charge = |filters: &[&str], parameters: &[(&'static str, i64)], in_list: Option<usize>| {
        stream(|objects| {
            let numbers = parameters.iter().map(|&(key, number)| (key, Value::Integer(number))).collect();
            let parameters = objects.dictionary(numbers);
            let parameters = match in_list {
                Some(nulls) => {
                    let mut values = vec![Value::Null; nulls];
                    values.push(parameters);
                    objects.array(values)
                }
                None => parameters,
            };
            let filter = if let [filter] = filters { name(filter) } else { objects.names(filters) };
            vec![("Filter", filter), ("DecodeParms", parameters)]
        })
    };
    assert_eq!(charge(&["AHx"], &ROW, None), Ok(300 * 4 + INPUT * 2));
    assert_eq!(charge(&["AHx", "A85"], &ROW, Some(1)), Ok(300 * 4 + INPUT * 2));
    assert_eq!(charge(&["AHx"], &[("Columns", 100)], None), Ok(INPUT * 2));
    assert_eq!(charge(&["AHx", "A85"], &ROW, None), Err(Refusal::Limit));
    assert_eq!(charge(&["AHx", "A85"], &ROW, Some(0)), Err(Refusal::Limit));
    for wrong in [("Predictor", 3), ("Columns", 65537), ("Colors", 33), ("BitsPerComponent", 3)] {
        assert_eq!(charge(&["AHx"], &[wrong], None), Err(Refusal::Limit), "{wrong:?}");
    }
}

#[test]
fn fax_images_need_their_size_and_no_end_of_block() {
    let fax = |columns, end: Option<bool>| {
        stream(|objects| {
            let mut entries = vec![("Columns", Value::Integer(columns)), ("Rows", Value::Integer(32))];
            entries.extend(end.map(|end| ("EndOfBlock", Value::Boolean(end))));
            let parameters = objects.dictionary(entries);
            image(64, 32, vec![("Filter", name("CCITTFaxDecode")), ("DP", parameters)])
        })
    };
    let raster = 64 * 32 * 8;
    assert_eq!(fax(64, Some(false)), Ok(raster + raster * 2));
    for (columns, end) in [(64, None), (64, Some(true)), (65, Some(false))] {
        assert_eq!(fax(columns, end), Err(Refusal::Limit), "{columns} {end:?}");
    }
}

#[test]
fn the_larger_size_in_a_picture_header_counts() {
    const HEADER: [u8; 17] = [0xff, 0xd8, 0xff, 0xc0, 0, 11, 8, 1, 0, 1, 0, 1, 1, 0x11, 0, 0xff, 0xda];
    let charge = |width, height, filters: &[&str], header: &[u8]| {
        page(|objects| {
            let filter = objects.names(filters);
            vec![("X", objects.picture(image(width, height, vec![("Filter", filter)]), Some(header)))]
        })
    };
    let jpeg = ["AHx", "DCTDecode"];
    assert_eq!(charge(16, 16, &jpeg, &HEADER), Ok(256 * 256 * 8 + INPUT * 2));
    assert_eq!(charge(512, 256, &jpeg, &HEADER), Ok(512 * 256 * 8 + INPUT * 2));
    assert_eq!(charge(16, 16, &jpeg, &[0xff]), Err(Refusal::Limit));
    assert_eq!(charge(16, 16, &["DCTDecode", "AHx"], &HEADER), Err(Refusal::Limit));
}

#[test]
fn structure_streams_are_charged_for_their_objects() {
    let charge = |filter: &str, inflated: Measured, next: &str| {
        let data = format!("1 0 obj<</W 1/Length 3{filter}>>stream\nabc\nendstream{next}");
        let mut set = WorkingSet::new(MAXIMUM_BYTES, |_| true);
        structures(data.as_bytes(), &mut set, Some(inflated)).map(|()| set.bytes())
    };
    let inflated = |length, consumed, complete| Measured { length, consumed, complete };
    assert_eq!(charge("", INFLATED, ""), Ok(0));
    assert_eq!(charge("/Filter/Fl", INFLATED, ""), Ok(100 * 256 + 4096));
    assert_eq!(charge("/Filter/Fl", inflated(100, 3, false), ""), Ok(4 * 1032 * 256 + 4096));
    assert_eq!(charge("/Filter/LZW", INFLATED, ""), Err(Refusal::Limit));
    for (width, count) in [("/W 1", 2), ("", 1)] {
        let next = format!(" 2 0 obj<<{width}/Filter/Fl>>stream\nabc\nendstream");
        assert_eq!(charge("/Filter/Fl", INFLATED, &next), Ok((100 * 256 + 4096) * count));
        assert_eq!(charge("/Filter/Fl", inflated(100, 60, true), &next), Err(Refusal::Limit), "{width}");
    }
    assert_eq!(charge("/Filter/Fl", inflated(3 * 1024 * 1024, 3, true), ""), Err(Refusal::Limit));
    let largest = MAXIMUM_BYTES / 256 - 16;
    assert_eq!(charge("/Filter/Fl", inflated(largest, 3, true), ""), Ok(MAXIMUM_BYTES));
    assert_eq!(charge("/Filter/Fl", inflated(largest + 1, 3, true), ""), Err(Refusal::Limit));
}

#[test]
fn short_keys_fax_predictor_and_deep_jpeg_header() {
    let fax = |end: bool, keys: [&'static str; 5]| {
        stream(|objects| {
            let parameters = objects.dictionary(vec![
                ("Predictor", Value::Integer(12)),
                ("Columns", Value::Integer(64)),
                ("Colors", Value::Integer(3)),
                ("BitsPerComponent", Value::Integer(16)),
                ("Rows", Value::Integer(32)),
                ("EndOfBlock", Value::Boolean(end)),
            ]);
            let filter = objects.names(&["AHx", "CCF"]);
            let parms = objects.array(vec![Value::Null, parameters]);
            let values = [Value::Integer(64), Value::Integer(32), Value::Integer(17), filter, parms];
            std::iter::once(("Subtype", name("Image"))).chain(keys.into_iter().zip(values)).collect()
        })
    };
    for keys in [["Width", "Height", "BitsPerComponent", "Filter", "DecodeParms"], ["W", "H", "BPC", "F", "DP"]] {
        assert_eq!(fax(false, keys), Ok(64 * 32 * 24 * 3 + 64 * 3 * 2 * 4));
        assert_eq!(fax(true, keys), Err(Refusal::Limit));
    }
    const DEEP: [u8; 17] = [0xff, 0xd8, 0xff, 0xc0, 0, 11, 12, 1, 0, 1, 0, 1, 1, 0x11, 0, 0xff, 0xda];
    let jpeg =
        page(|objects| vec![("X", objects.picture(image(16, 16, vec![("Filter", name("DCTDecode"))]), Some(&DEEP)))]);
    assert_eq!(jpeg, Ok(256 * 256 * 16 + INPUT * 2));
}
