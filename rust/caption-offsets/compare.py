import argparse
import hashlib
from pathlib import Path
import random
import subprocess
import tempfile

def sha(b): return hashlib.sha256(b).hexdigest()

def corpus(path):
    r=random.Random(4493)
    with path.open('w', encoding='ascii', newline='\n') as f:
        for i in range(5000):
            text=r.choice(['','a','я','سلام','a🤡','漢字́','⚙️','👨‍👩‍👧‍👦','𝕏'])*r.randrange(0,40)
            length=len(text.encode('utf-16-le'))//2
            n=r.randrange(0,100)
            items=[]
            for j in range(n):
                start=r.randrange(-30,length+31)
                end=start+r.randrange(0,35)
                items.append((start,end,int(r.randrange(4)==0)))
            if i%5==0 and items:
                items += [items[0],items[-1]]
            items.sort(key=lambda i:-i[0])
            f.write(' '.join(map(str,[length,len(items),*(v for item in items for v in item)]))+'\n')

def run(cmd, **kw): subprocess.run([str(x) for x in cmd],check=True,**kw)

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument('--reference',type=Path)
    parser.add_argument('--swiftc',default='swiftc')
    parser.add_argument('--rustc',default='rustc')
    a=parser.parse_args()
    root=Path(__file__).resolve().parents[2]
    file='packages/InputTextView/Sources/InputTextView/LoomCaptionSpans.swift'
    if a.reference:
        original=a.reference.read_text()
    else:
        original=subprocess.check_output(['git','show','bdb9d26c8f532383c58adf0b0291f6a775892044'],cwd=root).decode()
    expected='bdb9d26c8f532383c58adf0b0291f6a775892044'
    raw=original.encode()
    if hashlib.sha1(f'blob {len(raw)}\0'.encode()+raw).hexdigest() != expected:
        raise SystemExit('Swift reference does not match the recorded blob')
    start=original.index('        var replacements: [NSRange] = []')
    finish=original.index('        for item in items {',start)
    body=original[start:finish].replace('guard case .CustomEmoji = item.type,','guard item.emoji,')
    body=body.replace('        for range in replacements.reversed() { displayed.replaceExactly(in: range, with: placeholder) }\n','')
    body=body.replace('        for item in items.reversed() {','        var chosen = Set<Int>()\n        for (index,item) in items.enumerated().reversed() {')
    body=body.replace('            replacements.append(NSRange(item.range))','            replacements.append(NSRange(item.range)); chosen.insert(index)')
    program='''import Foundation
struct Item { let range: Range<Int>; let emoji: Bool }
while let line=readLine() {
 var tokens=line.split(separator:" ").makeIterator()
 func value()->Int { Int(tokens.next()!)! }
 let length=value(), count=value()
 let items=(0..<count).map { _ in let a=value(),b=value(),e=value(); return Item(range:a..<b,emoji:e==1) }
 let source=String(repeating:"a",count:length) as NSString
'''+body+'''
 let result=items.enumerated().map { index,item in
  let lower=mapped(item.range.lowerBound), upper=mapped(item.range.upperBound)
  return "\\(lower),\\(upper),\\(chosen.contains(index) ? 1 : 0),\\(item.emoji && replacements.contains(NSRange(item.range)) ? 1 : 0)"
 }
 print(result.joined(separator:";"))
}
'''
    crate=Path(__file__).resolve().parent
    with tempfile.TemporaryDirectory() as d:
        d=Path(d); (d/'main.swift').write_text(program)
        corpus(d/'cases.txt')
        suffix='.exe' if __import__('os').name=='nt' else ''
        sw=d/('swift'+suffix); ru=d/('rust'+suffix); lib=d/'libtelegram_caption_offsets.rlib'
        run([a.swiftc,'-O','-whole-module-optimization','-module-cache-path',d/'swift-cache',d/'main.swift','-o',sw])
        run([a.rustc,'--edition=2024','--crate-name','telegram_caption_offsets','--crate-type=rlib','-O',crate/'src/lib.rs','-o',lib])
        run([a.rustc,'--edition=2024','--test','-O',crate/'tests/offsets.rs','--extern',f'telegram_caption_offsets={lib}','-o',d/('tests'+suffix)])
        run([d/('tests'+suffix)])
        run([a.rustc,'--edition=2024','-O',crate/'examples/compare.rs','--extern',f'telegram_caption_offsets={lib}','-o',ru])
        for exe,name in [(sw,'old'),(ru,'new')]:
            with (d/'cases.txt').open('rb') as input,(d/name).open('wb') as output: run([exe],stdin=input,stdout=output)
        old=(d/'old').read_bytes().replace(b'\r\n',b'\n')
        new=(d/'new').read_bytes().replace(b'\r\n',b'\n')
        if len(old.splitlines()) != 5000 or old != new:
            raise SystemExit('Swift/Rust comparison differs or is incomplete')
        print('5000 cases, zero mismatches; cases',sha((d/'cases.txt').read_bytes()),'answers',sha(old))
if __name__=='__main__': main()
