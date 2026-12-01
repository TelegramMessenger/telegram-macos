import ctypes
from functools import lru_cache


@lru_cache(maxsize=1)
def window_api():
    graphics = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
    foundation = ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
    graphics.CGWindowListCopyWindowInfo.argtypes = [ctypes.c_uint32, ctypes.c_uint32]
    graphics.CGWindowListCopyWindowInfo.restype = ctypes.c_void_p
    foundation.CFArrayGetCount.argtypes = [ctypes.c_void_p]
    foundation.CFArrayGetCount.restype = ctypes.c_long
    foundation.CFArrayGetValueAtIndex.argtypes = [ctypes.c_void_p, ctypes.c_long]
    foundation.CFArrayGetValueAtIndex.restype = ctypes.c_void_p
    foundation.CFDictionaryGetValue.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
    foundation.CFDictionaryGetValue.restype = ctypes.c_void_p
    foundation.CFNumberGetValue.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_void_p]
    foundation.CFNumberGetValue.restype = ctypes.c_bool
    foundation.CFRelease.argtypes = [ctypes.c_void_p]
    return graphics, foundation


def read_windows():
    graphics, foundation = window_api()
    array = graphics.CGWindowListCopyWindowInfo(1, 0)
    if not array:
        raise ValueError("window enumeration unavailable; cannot verify Telegram-only update UI")
    try:
        result = []
        for index in range(foundation.CFArrayGetCount(array)):
            entry = foundation.CFArrayGetValueAtIndex(array, index)
            row = {}
            for name, key in (("pid", "kCGWindowOwnerPID"), ("window_id", "kCGWindowNumber")):
                number = foundation.CFDictionaryGetValue(entry, ctypes.c_void_p.in_dll(graphics, key))
                value = ctypes.c_int64()
                if not number or not foundation.CFNumberGetValue(number, 4, ctypes.byref(value)):
                    raise ValueError("window ownership unavailable; cannot verify Telegram-only update UI")
                row[name] = value.value
            result.append(row)
        return result
    finally:
        foundation.CFRelease(array)
