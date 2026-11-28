from pathlib import Path
import subprocess
import sys
root=Path(__file__).resolve().parents[2]
out=Path(sys.argv[2]).resolve()
out.mkdir(parents=True, exist_ok=True)
maps=Path(sys.argv[1]).resolve()
base=['xcrun','swiftc','-target','x86_64-apple-macos10.13','-swift-version','5','-module-cache-path',str(out/'cache')]
clang=['-Xcc','-I'+str(root/'packages/Svg/PublicHeaders/SvgCore'),'-Xcc','-I'+str(root/'submodules/telegram-ios/submodules/libphonenumber/PublicHeaders')]
for name in ['DocumentNative','Svg','SvgCore','OCR','TGPassportMRZ','libphonenumber']:
    clang+=['-Xcc','-fmodule-map-file='+str(maps/(name+'.modulemap'))]
for module in ['DocumentXPC','DocumentServer']:
    files=sorted((root/'packages/DocumentXPC/Sources'/module).glob('*.swift'))
    cmd=base+['-typecheck','-module-name',module,'-I',str(out)]+clang+list(map(str,files))
    with (out/(module+'.log')).open('w') as log:
        subprocess.run(cmd,stdout=log,stderr=subprocess.STDOUT,check=True)
    print(module+' x86_64 macOS 10.13 typecheck passed',flush=True)
    if module=='DocumentXPC':
        subprocess.run(base+['-emit-module','-module-name',module,'-emit-module-path',str(out/(module+'.swiftmodule'))]+clang+list(map(str,files)),stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,check=True)
