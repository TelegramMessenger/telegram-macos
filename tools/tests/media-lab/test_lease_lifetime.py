from pathlib import Path
import os
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]


class LeaseLifetimeTests(unittest.TestCase):
    def test_continuously_busy_client_queues_release_each_autoreleased_lease(self):
        source = (ROOT / 'packages/MediaDecodeXPC/Sources/MediaDecodeXPC/MediaDecodeClient.swift').read_text()
        with tempfile.TemporaryDirectory(prefix='media-lease-') as directory:
            directory = Path(directory)
            native = directory / 'Lease.m'
            native.write_text('''#import <Foundation/Foundation.h>
#include <stdatomic.h>
static _Atomic int live;
@interface Lease : NSObject
@end
@implementation Lease
- (id)init { self = [super init]; atomic_fetch_add(&live, 1); return self; }
- (void)dealloc { atomic_fetch_sub(&live, 1); [super dealloc]; }
@end
void makeLease(void) { [[[Lease alloc] init] autorelease]; }
int liveLeases(void) { return atomic_load(&live); }
''')
            obj = directory / 'Lease.o'
            subprocess.run(['clang', '-c', str(native), '-o', str(obj)], check=True, capture_output=True)
            for label in ['org.telegram.MediaDecode.client', 'org.telegram.MediaDecode.stream-replies']:
                line = next(line for line in source.splitlines() if '"' + label + '"' in line)
                queue = line[line.index('DispatchQueue('):]
                program = '''import Foundation
@_silgen_name("makeLease") func makeLease()
@_silgen_name("liveLeases") func liveLeases() -> Int32
let queue = QUEUE
let done = DispatchSemaphore(value: 0)
for _ in 0..<30 {
    queue.async {
        precondition(liveLeases() == 0, "previous reply still retains its native surface lease")
        makeLease()
        precondition(liveLeases() == 1)
    }
}
queue.async { precondition(liveLeases() == 0); done.signal() }
precondition(done.wait(timeout: .now() + 2) == .success)
'''.replace('QUEUE', queue)
                (directory / 'main.swift').write_text(program)
                binary = directory / 'test'
                env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-lease-clang')
                build = subprocess.run(['swiftc', str(directory / 'main.swift'), str(obj), '-o', str(binary)], env=env, capture_output=True, text=True)
                self.assertEqual(build.returncode, 0, build.stderr)
                result = subprocess.run([str(binary)], capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == '__main__':
    unittest.main()
