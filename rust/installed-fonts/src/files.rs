use crate::{Catalog, Face, Style};
use open_type::{CharMap, Font, GlyphNames, Tables, is_default_ignorable, is_emoji_presentation, parse_names};
use std::fs::{self, File, Metadata};
use std::io::{Read, Seek, SeekFrom};
use std::path::{MAIN_SEPARATOR_STR, Path, PathBuf};
use std::sync::OnceLock;
use telegram_characters::{cluster_end, composed};

const MAXIMUM_FILE_BYTES: u64 = 1 << 28;
const EMOJI: &str = "AppleColorEmoji";
const MISSING: &str = "LastResort";
const TEXT_TABLES: &[&[u8; 4]] = &[b"head", b"maxp", b"hhea", b"hmtx", b"cmap", b"GSUB", b"GPOS"];
const PRINTED_TABLES: &[&[u8; 4]] = &[
    b"head", b"maxp", b"hhea", b"hmtx", b"cmap", b"GSUB", b"GPOS", b"OS/2", b"post", b"name", b"loca", b"cvt ",
    b"fpgm", b"prep",
];

#[derive(Default)]
pub struct Preferences {
    pub directories: Vec<String>,
    pub emoji: Vec<String>,
    pub text: Vec<String>,
    pub fallbacks: Vec<String>,
    pub printed: Vec<String>,
    pub monospaced: Vec<String>,
}

pub struct InstalledFonts {
    preferences: Preferences,
    found: OnceLock<(Catalog<'static>, Vec<Place>)>,
}

#[derive(Debug, PartialEq)]
pub struct Text<'a> {
    pub width: f64,
    pub runs: Vec<(&'a str, Vec<u16>)>,
}

struct Place {
    path: PathBuf,
    face: usize,
    font: OnceLock<Option<Font<'static>>>,
    coverage: OnceLock<CharMap>,
}

pub struct OpenFont {
    file: File,
    tables: Tables,
}

fn read(mut file: &File, start: usize, count: usize) -> Option<Vec<u8>> {
    let mut bytes = Vec::new();
    file.seek(SeekFrom::Start(start as u64)).ok()?;
    file.take(count as u64).read_to_end(&mut bytes).ok()?;
    (bytes.len() == count).then_some(bytes)
}

fn open(path: &Path) -> Option<(File, Vec<Tables>)> {
    let is_font = |data: Metadata| data.is_file() && data.len() <= MAXIMUM_FILE_BYTES;
    if !is_font(fs::metadata(path).ok()?) {
        return None;
    }
    let file = File::open(path).ok()?;
    if !is_font(file.metadata().ok()?) {
        return None;
    }
    let faces = Tables::all(|start, count| read(&file, start, count));
    Some((file, faces))
}

impl OpenFont {
    pub fn tables(&self) -> Vec<u8> {
        self.packed(PRINTED_TABLES, Some(b"glyf"))
    }

    pub fn outline(&self, start: usize, count: usize) -> Option<Vec<u8>> {
        self.tables.part(b"glyf", start, count, |start, count| read(&self.file, start, count))
    }

    fn packed(&self, tags: &[&[u8; 4]], large: Option<&[u8; 4]>) -> Vec<u8> {
        self.tables.packed(tags, large, |start, count| read(&self.file, start, count))
    }
}

impl Place {
    fn open(&self) -> Option<OpenFont> {
        let (file, mut faces) = open(&self.path)?;
        (self.face < faces.len()).then(|| OpenFont { file, tables: faces.swap_remove(self.face) })
    }

    fn font(&self) -> Option<&Font<'static>> {
        let open =
            || Some(Font::new(open_type::Face::faces(&self.open()?.packed(TEXT_TABLES, None)).first()?)?.into_owned());
        self.font.get_or_init(open).as_ref()
    }

    fn covers(&self, scalar: char) -> bool {
        let read = || {
            let tables = self.open().map(|font| font.packed(&[b"maxp", b"cmap"], None)).unwrap_or_default();
            open_type::Face::faces(&tables).first().map(Font::coverage).unwrap_or_default()
        };
        self.coverage.get_or_init(read).get(scalar.into()).is_some()
    }
}

fn has_extension(path: &Path, allowed: &[&str]) -> bool {
    path.extension()
        .and_then(|found| found.to_str())
        .is_some_and(|found| allowed.iter().any(|extension| found.eq_ignore_ascii_case(extension)))
}

fn font_files(directory: &str) -> Vec<PathBuf> {
    let (mut files, mut folders) = (Vec::new(), vec![PathBuf::from(directory)]);
    while let Some(folder) = folders.pop() {
        for entry in fs::read_dir(folder).into_iter().flatten().flatten() {
            let path = entry.path();
            if entry.file_type().is_ok_and(|kind| kind.is_dir()) {
                folders.push(path);
            } else if has_extension(&path, &["ttf", "otf", "ttc", "otc"]) {
                files.push(path);
            }
        }
    }
    files.sort_by_cached_key(|path| composed(&path.to_string_lossy().replace(MAIN_SEPARATOR_STR, "/")).into_owned());
    files
}

fn strs(values: &[String]) -> Vec<&str> {
    values.iter().map(String::as_str).collect()
}

impl InstalledFonts {
    pub fn new(preferences: Preferences) -> Self {
        Self { preferences, found: OnceLock::new() }
    }

    fn found(&self) -> &(Catalog<'static>, Vec<Place>) {
        self.found.get_or_init(|| {
            let (mut places, mut records) = (Vec::new(), Vec::new());
            for path in self.preferences.directories.iter().flat_map(|directory| font_files(directory)) {
                let Some((file, faces)) = open(&path) else { continue };
                for (face, tables) in faces.iter().enumerate() {
                    let names = tables.table(b"name", |start, count| read(&file, start, count));
                    records.push((names.map(|names| parse_names(&names)).unwrap_or_default(), tables.has(b"glyf")));
                    places.push(Place { path: path.clone(), face, font: OnceLock::new(), coverage: OnceLock::new() });
                }
            }
            let names: Vec<_> = records
                .iter()
                .map(|(names, _)| {
                    let styles = names.full_style.iter().chain(&names.style).map(String::as_str).collect();
                    [strs(&names.family), styles, strs(&names.post_script)]
                })
                .collect();
            let faces: Vec<_> = names
                .iter()
                .zip(&records)
                .zip(&places)
                .map(|(([families, styles, post_script], &(_, has_outlines)), place)| Face {
                    families,
                    styles,
                    post_script,
                    true_type: has_extension(&place.path, &["ttf", "ttc"]),
                    has_outlines,
                })
                .collect();
            (Catalog::new(&faces).into_owned(), places)
        })
    }

    pub fn text<'a>(&'a self, name: Option<&'a str>, text: &str) -> Option<Text<'a>> {
        let (catalog, places) = self.found();
        let font = |index: usize| places[index].font();
        let (families, emoji) = (strs(&self.preferences.text), strs(&self.preferences.emoji));
        let typeface = catalog.typeface(name, &families, &emoji, |index| font(index).is_some())?;
        let emoji = typeface.emoji.map(|index| (EMOJI, index));
        let fallbacks = || {
            let named = |family: &'a String| Some((family.as_str(), catalog.named(family)?));
            self.preferences.fallbacks.iter().filter_map(named)
        };
        let shape = |letter: &str| {
            let is_picture = name == Some(EMOJI)
                || !letter.contains('\u{FE0E}')
                    && letter.chars().any(|scalar| {
                        matches!(scalar, '\u{200D}' | '\u{20E3}' | '\u{FE0F}') || is_emoji_presentation(scalar.into())
                    });
            let own = if is_picture { [emoji, typeface.text] } else { [typeface.text, emoji] };
            let shaped =
                own.into_iter().flatten().chain(fallbacks()).find_map(|(name, index)| {
                    font(index)?.shape(letter).map(|shape| (name, shape.glyphs, shape.width))
                });
            shaped.unwrap_or_else(|| {
                let missing = letter.chars().filter(|&scalar| !is_default_ignorable(scalar.into())).count();
                (MISSING, vec![1; missing], missing as f64)
            })
        };
        let (mut result, mut start) = (Text { width: 0.0, runs: Vec::new() }, 0);
        while start < text.len() {
            let end = cluster_end(text, start);
            let (name, glyphs, width) = shape(&text[start..end]);
            result.width += width;
            match result.runs.last_mut() {
                Some(last) if last.0 == name => last.1.extend(glyphs),
                _ if glyphs.is_empty() => {}
                _ => result.runs.push((name, glyphs)),
            }
            start = end;
        }
        Some(result)
    }

    pub fn glyph_names(&self, name: Option<&str>) -> Option<&GlyphNames> {
        let (catalog, places) = self.found();
        let (families, emoji) = (strs(&self.preferences.text), strs(&self.preferences.emoji));
        let typeface = catalog.typeface(name, &families, &emoji, |index| places[index].font().is_some())?;
        Some(places[typeface.primary].font()?.glyph_names())
    }

    fn printed(&self, is_monospaced: bool) -> Vec<&str> {
        strs(if is_monospaced { &self.preferences.monospaced } else { &self.preferences.printed })
    }

    pub fn file(&self, name: Option<&str>, is_monospaced: bool, style: Style) -> Option<usize> {
        self.found().0.file(name, &self.printed(is_monospaced), style)
    }

    pub fn covering(&self, scalar: char, is_monospaced: bool, style: Style) -> Option<usize> {
        let (catalog, places) = self.found();
        catalog.covering(scalar, &self.printed(is_monospaced), style, |index, scalar| places[index].covers(scalar))
    }

    pub fn len(&self) -> usize {
        self.found().1.len()
    }

    pub fn is_empty(&self) -> bool {
        self.len() == 0
    }

    pub fn path(&self, file: usize) -> Option<&Path> {
        self.found().1.get(file).map(|place| place.path.as_path())
    }

    pub fn open(&self, file: usize) -> Option<OpenFont> {
        self.found().1.get(file)?.open()
    }
}
