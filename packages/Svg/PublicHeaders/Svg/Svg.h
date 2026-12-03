#import <AppKit/AppKit.h>
#import "SvgCore.h"

NSImage * _Nullable drawSvgImageNano(NSData * _Nonnull data, CGSize size, NSArray<NSDictionary *> * _Nullable slotItems);
NSImage * _Nullable renderPreparedImage(NSData * _Nonnull data, CGSize size, NSColor * _Nonnull backgroundColor, CGFloat scale);
NSImage * _Nullable drawSvgImage(NSData * _Nonnull data, CGSize size, NSColor * _Nullable backgroundColor, NSColor * _Nullable foregroundColor, CGFloat scale, bool opaque);
