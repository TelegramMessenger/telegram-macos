#import "MacKeyboardLayout.h"
#import <Carbon/Carbon.h>

NSString *MacLatinCharacter(unsigned short keyCode) {
    id source = CFBridgingRelease(TISCopyCurrentASCIICapableKeyboardLayoutInputSource());
    NSData *layout = source ? (__bridge NSData *)TISGetInputSourceProperty((__bridge TISInputSourceRef)source, kTISPropertyUnicodeKeyLayoutData) : nil;
    if (!layout) {
        return nil;
    }
    UniChar characters[255];
    UniCharCount length = 0;
    UInt32 deadKeyState = 0;
    OSStatus status = UCKeyTranslate(layout.bytes, keyCode, kUCKeyActionDown, 0, LMGetKbdType(), 0, &deadKeyState, sizeof(characters) / sizeof(UniChar), &length, characters);
    return status == noErr && length > 0 ? [NSString stringWithCharacters:characters length:length] : nil;
}
