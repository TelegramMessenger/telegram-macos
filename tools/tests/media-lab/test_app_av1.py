from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]
BETA = '2e2f1ee125122923c72ff9916c646e0ddf0daff6'


class AppAV1Tests(unittest.TestCase):
    def test_app_codec_selection_matches_current_beta_with_service_codecs(self):
        shared = ROOT / 'submodules/telegram-ios'
        binding = shared / 'submodules/FFMpegBinding'
        revision = subprocess.check_output(['git', 'rev-parse', BETA + ':submodules/telegram-ios'], cwd=ROOT, text=True).strip()
        pinned = {}
        for name in ['FFMpegAVCodec.m', 'FFMpegAVCodecContext.m']:
            pinned[name] = subprocess.check_output(['git', 'show', revision + ':submodules/FFMpegBinding/Sources/' + name], cwd=shared)
            self.assertEqual((binding / 'Sources' / name).read_bytes(), pinned[name])
        ffmpeg = ROOT / 'core-xprojects/FFmpeg/build/ffmpeg'
        with tempfile.TemporaryDirectory(prefix='media-app-av1-') as directory:
            directory = Path(directory)
            source = directory / 'Beta.m'
            source.write_bytes(pinned['FFMpegAVCodec.m'])
            common = ['xcrun', 'clang', '-fobjc-arc', '-O2', '-I', str(binding / 'Public'), '-I', str(ffmpeg / 'include')]
            baseline = directory / 'Beta.o'
            subprocess.run(common + ['-DFFMpegAVCodec=BetaFFMpegAVCodec', '-c', str(source), '-o', str(baseline)], check=True)
            main = directory / 'main.m'
            main.write_text('''#import <Foundation/Foundation.h>
#import <FFMpegBinding/FFMpegAVCodec.h>
#include <libavcodec/avcodec.h>
#include <assert.h>
@interface BetaFFMpegAVCodec: NSObject
+ (instancetype)findForId:(int)codecId preferHardwareAccelerationCapable:(_Bool)hardware;
- (void *)impl;
@end
int main(void) {
    @autoreleasepool {
        const enum AVCodecID ids[] = {AV_CODEC_ID_AV1, AV_CODEC_ID_H264, AV_CODEC_ID_HEVC, AV_CODEC_ID_VP9};
        for (int hardware = 0; hardware <= 1; hardware++) {
            for (int index = 0; index < 4; index++) {
                const AVCodec *actual = [[FFMpegAVCodec findForId:ids[index] preferHardwareAccelerationCapable:hardware] impl];
                const AVCodec *expected = [[BetaFFMpegAVCodec findForId:ids[index] preferHardwareAccelerationCapable:hardware] impl];
                assert(actual && expected && actual->id == expected->id && strcmp(actual->name, expected->name) == 0);
                printf("codec=%s hardware preference=%d matches current beta\\n", actual->name, hardware);
            }
        }
    }
    return 0;
}
''')
            command = common + [str(binding / 'Sources/FFMpegAVCodec.m'), str(main), str(baseline)]
            command += [str(ffmpeg / f'lib/lib{name}.a') for name in ['avformat', 'avcodec', 'avutil']]
            command += [str(ROOT / f'core-xprojects/{name}/build/{name}/lib/{library}.a') for name, library in [('libvpx', 'libvpx'), ('libopus', 'libopus'), ('dav1d', 'libdav1d')]]
            for framework in ['Foundation', 'CoreMedia', 'CoreVideo', 'VideoToolbox', 'AudioToolbox']:
                command += ['-framework', framework]
            binary = directory / 'app-av1'
            subprocess.run(command + ['-lz', '-lbz2', '-liconv', '-o', str(binary)], check=True)
            subprocess.run([str(binary)], check=True)


if __name__ == '__main__':
    unittest.main()
