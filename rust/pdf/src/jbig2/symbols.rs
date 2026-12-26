use super::bitmap::Template;
use super::{Bitmap, Coder, Contexts, Decoder, Fax, Input, Invalid, Rc, Result, Segment, Size, Table, check, spend};

#[derive(Clone, Copy)]
enum Field {
    Time,
    First,
    Step,
    X,
    Y,
    Width,
    Height,
    Size,
    Inner,
    Refines,
}

struct Source<'a, 'b> {
    input: Input<'a>,
    coder: Option<Coder<'a>>,
    bits: usize,
    symbols: Option<Table>,
    tables: Vec<&'b Table>,
    contexts: Vec<u8>,
    indices: Vec<u8>,
}

impl<'a, 'b> Source<'a, 'b> {
    fn new(input: Input<'a>, huffman: bool, count: usize) -> Self {
        let bits = (count.next_power_of_two().ilog2() as usize).max(usize::from(huffman));
        let coder = (!huffman).then(|| Coder::new(input.rest));
        Self {
            input,
            coder,
            bits,
            symbols: None,
            tables: Vec::new(),
            contexts: if huffman { Vec::new() } else { vec![0; 10 * 512] },
            indices: if huffman { Vec::new() } else { vec![0; 2 << bits] },
        }
    }

    fn number(&mut self, field: Field, bits: usize) -> Result<Option<i64>> {
        let index = field as usize;
        if let Some(coder) = &mut self.coder {
            coder.number(&mut self.contexts[index * 512..(index + 1) * 512])
        } else if let Some(table) = self.tables.get(index) {
            table.number(&mut self.input)
        } else {
            Ok(Some(self.input.bits(bits)? as i64))
        }
    }

    fn value(&mut self, field: Field) -> Result<i64> {
        Ok(self.number(field, 1)?.unwrap_or(0))
    }

    fn index(&mut self) -> Result<usize> {
        if let Some(coder) = &mut self.coder {
            Ok(coder.symbol(&mut self.indices, self.bits))
        } else if let Some(symbols) = &self.symbols {
            usize::try_from(symbols.number(&mut self.input)?.unwrap_or(0)).map_err(|_| Invalid)
        } else {
            self.input.bits(self.bits)
        }
    }

    fn dictionary_number(&mut self, states: &mut [u8], known: &[&Table], index: usize) -> Result<Option<i64>> {
        if let Some(coder) = &mut self.coder {
            coder.number(states)
        } else {
            known.get(index).ok_or(Invalid)?.number(&mut self.input)
        }
    }

    fn refine_symbol<F: Fax>(
        &mut self,
        decoder: &mut Decoder<'_, '_, F>,
        contexts: &mut Contexts,
        size: Size,
        old: &Bitmap,
        offset: (i64, i64),
        template: &Template,
    ) -> Result<Bitmap> {
        if let Some(coder) = &mut self.coder {
            return decoder.refine(coder, contexts, size, old, offset, template);
        }
        let n = usize::try_from(self.value(Field::Size)?).map_err(|_| Invalid)?;
        self.input.align();
        let mut coder = Coder::new(self.input.take(n)?);
        decoder.refine(&mut coder, contexts, size, old, offset, template)
    }
}

struct Text {
    refinement: Option<Template>,
    strip: usize,
    corner: usize,
    turned: bool,
    rule: usize,
    black: bool,
    offset: i64,
}

impl Text {
    fn new(flags: usize, refinement: Option<Template>) -> Self {
        Self {
            refinement,
            strip: (flags >> 2) & 3,
            corner: (flags >> 4) & 3,
            turned: flags & 64 != 0,
            rule: (flags >> 7) & 3,
            black: flags & 512 != 0,
            offset: ((flags >> 10) & 15) as i64 - ((flags >> 10) & 16) as i64,
        }
    }
}

fn text_codes(input: &mut Input<'_>, count: usize) -> Result<Table> {
    let mut lines = Vec::with_capacity(35);
    for i in 0..35 {
        lines.push((i, input.bits(4)?, 0));
    }
    let runs = Table::new(&lines);
    let mut lengths = Vec::with_capacity(count);
    while lengths.len() < count {
        let code = runs.number(input)?.unwrap_or(0);
        let (length, repeat) = match code {
            32 => (lengths.last().copied().unwrap_or(0), input.bits(2)? + 3),
            33 => (0, input.bits(3)? + 3),
            34 => (0, input.bits(7)? + 11),
            _ => (code as usize, 1),
        };
        lengths.resize(count.min(lengths.len() + repeat), length);
    }
    input.align();
    lines.clear();
    lines.extend(lengths.into_iter().enumerate().map(|(index, length)| (index as i64, length, 0)));
    Ok(Table::new(&lines))
}

impl<F: Fax> Decoder<'_, '_, F> {
    fn previous(&mut self, others: &[&Segment]) -> Result<Vec<Rc<Bitmap>>> {
        let lists = others.iter().filter_map(|segment| match segment {
            Segment::Symbols { images, .. } => Some(images.as_slice()),
            _ => None,
        });
        let count = lists.clone().try_fold(0usize, |n, list| n.checked_add(list.len())).ok_or(Invalid)?;
        spend(self.budget, count, 8, 1)?;
        check(count <= 1 << 20)?;
        let mut symbols = Vec::with_capacity(count);
        for list in lists {
            symbols.extend_from_slice(list);
        }
        Ok(symbols)
    }

    pub(super) fn read_text(&mut self, mut input: Input<'_>, size: Size, others: &[&Segment]) -> Result<Bitmap> {
        let flags = input.unsigned(2)?;
        let symbols = self.previous(others)?;
        let huffman = flags & 1 != 0;
        let choices = if huffman { input.unsigned(2)? } else { 0 };
        let refinement = if flags & 2 != 0 {
            let id = flags >> 15;
            Some(Template { id, places: input.places(if id == 0 { 2 } else { 0 })?, predicted: false })
        } else {
            None
        };
        let look = Text::new(flags, refinement);
        let count = input.unsigned(4)?;
        spend(self.budget, symbols.len(), 4, 1)?;
        let mut source = Source::new(input, huffman, symbols.len());
        if huffman {
            let tables = Table::select(
                choices,
                [
                    (0, 3, &[6, 7]),
                    (2, 3, &[8, 9, 10]),
                    (4, 3, &[11, 12, 13]),
                    (6, 3, &[14, 15]),
                    (8, 3, &[14, 15]),
                    (10, 3, &[14, 15]),
                    (12, 3, &[14, 15]),
                    (14, 1, &[1]),
                ],
                others,
            )?;
            source.symbols = Some(text_codes(&mut source.input, symbols.len())?);
            source.tables = [2, 0, 1, 5, 6, 3, 4, 7].map(|i| tables[i]).to_vec();
        }
        let mut refining = Contexts::new(1 << 13, self.budget)?;
        self.text(&mut source, &mut refining, size, count, &symbols, &look)
    }

    fn text(
        &mut self,
        source: &mut Source<'_, '_>,
        refining: &mut Contexts,
        size: Size,
        count: usize,
        symbols: &[Rc<Bitmap>],
        look: &Text,
    ) -> Result<Bitmap> {
        let mut image = Bitmap::new(size, self.budget, look.black)?;
        let strip = 1 << look.strip;
        let mut time = -source.value(Field::Time)? * strip;
        let mut start = 0i64;
        let mut drawn = 0;
        while drawn < count {
            spend(self.budget, 16, 1, 1)?;
            time += source.value(Field::Time)? * strip;
            start += source.value(Field::First)?;
            check(time.abs() < 1 << 40 && start.abs() < 1 << 40)?;
            let mut place = start;
            loop {
                check(drawn < count && place.abs() < 1 << 24 && time.abs() < 1 << 24)?;
                let row = time + if strip == 1 { 0 } else { source.number(Field::Inner, look.strip)?.unwrap_or(0) };
                let mut symbol = symbols.get(source.index()?).ok_or(Invalid)?.as_ref();
                let refined;
                if let Some(template) = &look.refinement
                    && source.value(Field::Refines)? != 0
                {
                    let wide = source.value(Field::Width)?;
                    let tall = source.value(Field::Height)?;
                    let dx = source.value(Field::X)?;
                    let dy = source.value(Field::Y)?;
                    let size = Size::new(
                        usize::try_from(symbol.size.width as i64 + wide).map_err(|_| Invalid)?,
                        usize::try_from(symbol.size.height as i64 + tall).map_err(|_| Invalid)?,
                    );
                    refined = source.refine_symbol(
                        self,
                        refining,
                        size,
                        symbol,
                        ((wide >> 1) + dx, (tall >> 1) + dy),
                        template,
                    )?;
                    symbol = &refined;
                }
                spend(self.budget, symbol.size.pixels() + 64, 1, 1)?;
                let right = look.corner > 1;
                let top = look.corner & 1 == 1;
                let along = if look.turned { symbol.size.height } else { symbol.size.width } as i64 - 1;
                let before = if look.turned { !top } else { right };
                if before {
                    place += along;
                }
                let (mut x, mut y) = if look.turned { (row, place) } else { (place, row) };
                if right {
                    x -= symbol.size.width as i64 - 1;
                }
                if !top {
                    y -= symbol.size.height as i64 - 1;
                }
                image.draw(symbol, (x, y), look.rule);
                if !before {
                    place += along;
                }
                drawn += 1;
                let Some(step) = source.number(Field::Step, 1)? else {
                    break;
                };
                place += step + look.offset;
            }
        }
        Ok(image)
    }

    pub(super) fn symbols(&mut self, mut input: Input<'_>, others: &[&Segment]) -> Result<Segment> {
        let flags = input.unsigned(2)?;
        let mut all = self.previous(others)?;
        let huffman = flags & 1 != 0;
        let refines = flags & 2 != 0;
        let id = (flags >> 10) & 3;
        let second = (flags >> 12) & 1;
        let places = input.places(if huffman {
            0
        } else if id == 0 {
            4
        } else {
            1
        })?;
        let template = Template { id, places, predicted: false };
        let more = input.places(if refines && second == 0 { 2 } else { 0 })?;
        let refine_template = Template { id: second, places: more, predicted: false };
        let shown = input.unsigned(4)?;
        let count = input.unsigned(4)?;
        check(count <= 1 << 18 && shown <= all.len() + count)?;
        let target = all.len() + count;
        spend(self.budget, target, 4, 1)?;
        let known = if huffman {
            Table::select(flags, [(2, 3, &[4, 5]), (4, 3, &[2, 3]), (6, 1, &[1]), (7, 1, &[1])], others)?
        } else {
            Vec::new()
        };
        let mut contexts = Contexts::new(1 << 16, self.budget)?;
        let mut refining = Contexts::new(1 << 13, self.budget)?;
        if flags & 256 != 0
            && let Some((old, retained)) = others.iter().rev().find_map(|segment| match segment {
                Segment::Symbols { kept, .. } => kept.as_ref(),
                _ => None,
            })
        {
            contexts.states.copy_from_slice(&old.states);
            refining.states.copy_from_slice(&retained.states);
        }
        let mut source = Source::new(input, huffman, target);
        if huffman {
            source.tables = [11, 6, 8, 15, 15, 15, 15, 1].map(Table::standard).to_vec();
        }
        let mut heights = [0u8; 512];
        let mut widths = [0u8; 512];
        let mut groups = [0u8; 512];
        let mut flips = [0u8; 512];
        let mut height = 0i64;
        let mut parts = Vec::new();
        while all.len() < target {
            spend(self.budget, 16, 1, 1)?;
            height += source.dictionary_number(&mut heights, &known, 0)?.unwrap_or(0);
            check((0..=1 << 16).contains(&height))?;
            let mut width = 0i64;
            let mut total = 0usize;
            parts.clear();
            while let Some(step) = source.dictionary_number(&mut widths, &known, 1)? {
                width += step;
                check(all.len() + parts.len() < target && (0..=1 << 16).contains(&width))?;
                let size = Size::new(width as usize, height as usize);
                if refines {
                    let amount = source.dictionary_number(&mut groups, &known, 3)?.unwrap_or(0);
                    let symbol = if amount == 1 {
                        let index = source.index()?;
                        let offset = (source.value(Field::X)?, source.value(Field::Y)?);
                        let old = all.get(index).ok_or(Invalid)?;
                        source.refine_symbol(self, &mut refining, size, old, offset, &refine_template)?
                    } else {
                        let look = Text::new(16, Some(Template { id: second, places: more, predicted: false }));
                        self.text(&mut source, &mut refining, size, amount.max(0) as usize, &all, &look)?
                    };
                    all.push(Rc::new(symbol));
                } else if huffman {
                    parts.push(size.width);
                    total = total.checked_add(size.width).ok_or(Invalid)?;
                } else if let Some(coder) = &mut source.coder {
                    all.push(Rc::new(self.generic(coder, &mut contexts, size, &template, None)?));
                }
            }
            if huffman && !refines {
                let bytes = known[2].number(&mut source.input)?.unwrap_or(0);
                source.input.align();
                let size = Size::new(total, height as usize);
                let image = if bytes == 0 {
                    let length = total.div_ceil(8).checked_mul(size.height).ok_or(Invalid)?;
                    Bitmap::packed(source.input.take(length)?, size, self.budget)?
                } else {
                    let n = usize::try_from(bytes).map_err(|_| Invalid)?;
                    self.fax(&mut Input::new(source.input.take(n)?), size)?
                };
                let mut left = 0;
                for &width in &parts {
                    all.push(Rc::new(image.part(left, width, self.budget)?));
                    left += width;
                }
            }
        }
        let mut index = 0;
        let mut visible = false;
        let mut images = Vec::new();
        while index < all.len() {
            let run = if let Some(coder) = &mut source.coder {
                coder.number(&mut flips)?
            } else {
                Table::standard(1).number(&mut source.input)?
            }
            .ok_or(Invalid)?;
            let run = usize::try_from(run).map_err(|_| Invalid)?;
            check(run <= all.len() - index)?;
            spend(self.budget, 16, 1, 1)?;
            if visible {
                check(self.budget.take(run * 8))?;
                images.extend_from_slice(&all[index..index + run]);
            }
            index += run;
            visible = !visible;
        }
        let kept = (flags & 512 != 0).then_some((contexts, refining));
        Ok(Segment::Symbols { images, kept })
    }
}
