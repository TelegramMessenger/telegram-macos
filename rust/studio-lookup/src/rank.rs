use crate::Refusal;
#[derive(Clone, Copy)]
pub struct Hit<'a> {
    pub bucket: usize,
    pub needs: u8,
    pub provides: u8,
    pub score: f64,
    pub parts: &'a [f64],
}
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Pick {
    pub index: usize,
    pub score: f64,
}
struct Candidate<'a> {
    index: usize,
    hit: Hit<'a>,
    score: f64,
    base: f64,
}
pub(crate) fn rank(hits: &[Hit<'_>], terms: usize, providers: [usize; 2]) -> Result<Vec<Pick>, Refusal> {
    if hits.len() > 400 { return Err(Refusal::PartCount); }
    if hits.is_empty() { return Ok(Vec::new()); }
    let mut pools: [Vec<Candidate<'_>>; 6] = Default::default();
    let mut best = 0.0f64;
    for (index, &hit) in hits.iter().enumerate() {
        if hit.parts.len() > terms { return Err(Refusal::PartCount); }
        if !(1..=5).contains(&hit.bucket) || hit.needs > 3 || hit.provides > 3 ||
            !hit.score.is_finite() || hit.score < 0.0 ||
            hit.parts.iter().any(|v| !v.is_finite() || *v < 0.0) { return Err(Refusal::InvalidScore); }
        best = best.max(hit.score);
        pools[hit.bucket].push(Candidate { index, hit, score: hit.score, base: 0.0 });
    }
    let mut needed = 0u8;
    let mut out = Vec::with_capacity(11);
    let mut strongest = vec![0.0f64; terms];
    let mut weights = vec![1.0; terms];
    for (bucket, limit) in [(1,5),(2,1),(3,2),(4,1),(5,2)] {
        let pool = &mut pools[bucket];
        let mut top = 0.0f64;
        for c in pool.iter_mut() {
            if bucket == 3 {
                let mut bonus = 0.0;
                for (i,&count) in providers.iter().enumerate() {
                    if needed & c.hit.provides & (1<<i) != 0 { bonus += c.score * 1.5 / count.max(1) as f64; }
                }
                c.score += bonus;
                if !c.score.is_finite() { return Err(Refusal::InvalidScore); }
            }
            top = top.max(c.score);
        }
        pool.retain(|c| c.score >= top*0.35 && c.score >= best*0.15);
        strongest.fill(0.0);
        weights.fill(1.0);
        for c in pool.iter_mut() {
            let mut sum = 0.0;
            for (s,&part) in strongest.iter_mut().zip(c.hit.parts) { *s = s.max(part); sum += part; }
            c.base = c.score-sum;
        }
        for picked in 0..limit.min(pool.len()) {
            let mut index = 0;
            let mut maximum = f64::NEG_INFINITY;
            for (i,c) in pool.iter().enumerate() {
                let mut value = c.base;
                for (&part,&weight) in c.hit.parts.iter().zip(&weights) { value += part * weight; }
                if !value.is_finite() { return Err(Refusal::InvalidScore); }
                if value > maximum { maximum = value; index = i; }
            }
            let pick = pool.remove(index);
            for (i,&part) in pick.hit.parts.iter().enumerate() { if part >= strongest[i]*0.5 && part>0.0 {weights[i]*=0.5;} }
            if bucket==1 && picked<2 { needed |= pick.hit.needs; }
            out.push(Pick{index:pick.index,score:pick.score});
        }
    }
    Ok(out)
}
pub fn map_rank(mut input: &[u8], output: &mut [u8]) -> bool {
    fn word(input:&mut &[u8])->Option<u64> {
        let (head,rest)=input.split_first_chunk::<8>()?;
        *input=rest; Some(u64::from_le_bytes(*head))
    }
    let mut read = || -> Option<Vec<Pick>> {
        let n=usize::try_from(word(&mut input)?).ok()?;
        let terms=usize::try_from(word(&mut input)?).ok()?;
        let providers=[usize::try_from(word(&mut input)?).ok()?,usize::try_from(word(&mut input)?).ok()?];
        if n>400 || terms>65536 || input.len()>64*1024*1024{return None;}
        let mut meta=Vec::with_capacity(n);
        let mut all=Vec::with_capacity(input.len()/8);
        for _ in 0..n {
            let bucket=usize::try_from(word(&mut input)?).ok()?;
            let needs=u8::try_from(word(&mut input)?).ok()?;
            let provides=u8::try_from(word(&mut input)?).ok()?;
            let score=f64::from_bits(word(&mut input)?);
            let count=usize::try_from(word(&mut input)?).ok()?;
            if count>terms || count.checked_mul(8)?>input.len(){return None;}
            let start=all.len();
            let (bytes,rest)=input.split_at_checked(count.checked_mul(8)?)?; input=rest;
            all.extend(bytes.as_chunks::<8>().0.iter().map(|b|f64::from_le_bytes(*b)));
            meta.push((bucket,needs,provides,score,start..all.len()));
        }
        if !input.is_empty(){return None;}
        let hits:Vec<_>=meta.into_iter().map(|(bucket,needs,provides,score,r)|Hit{bucket,needs,provides,score,parts:&all[r]}).collect();
        rank(&hits,terms,providers).ok()
    };
    let Some(picks)=read() else{return false;};
    if output.len()!=8+11*16{return false;}
    output.fill(0);
    output[..8].copy_from_slice(&(picks.len() as u64).to_le_bytes());
    for (record,pick) in output[8..].chunks_exact_mut(16).zip(picks) {
        record[..8].copy_from_slice(&(pick.index as u64).to_le_bytes());
        record[8..].copy_from_slice(&pick.score.to_bits().to_le_bytes());
    }
    true
}
