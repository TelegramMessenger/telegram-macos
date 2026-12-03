import struct


def crc(data, bits, polynomial):
    value = 0
    for byte in data:
        value ^= byte << (bits - 8)
        for _ in range(8):
            value = ((value << 1) ^ (polynomial if value & (1 << (bits - 1)) else 0)) & ((1 << bits) - 1)
    return value


def write_short_flac(path, blocks=64):
    info = struct.pack('>HH', 16, 16) + bytes(6)
    info += struct.pack('>Q', (192000 << 44) | (15 << 36) | (blocks * 16)) + bytes(16)
    result = bytearray(b'fLaC\x80\x00\x00\x22' + info)
    for index in range(blocks):
        header = bytes([0xff, 0xf8, 0x60, 0x08, index, 15])
        frame = header + bytes([crc(header, 8, 0x07), 0x02])
        frame += struct.pack('>16h', *[((index * 16 + sample) % 128 - 64) * 128 for sample in range(16)])
        result += frame + struct.pack('>H', crc(frame, 16, 0x8005))
    path.write_bytes(result)
