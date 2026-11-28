#import "Svg.h"

NSImage * _Nullable drawSvgImageNano(NSData * _Nonnull data, CGSize size, NSArray<NSDictionary *> * _Nullable slotItems) {
    NSMutableArray *slots = [[NSMutableArray alloc] init];
    for (NSDictionary *slot in slotItems) {
        NSImage *image = slot[@"image"];
        CGImageRef pixels = [image CGImageForProposedRect:NULL context:nil hints:nil];
        if (pixels != NULL) [slots addObject:@{@"cgImage": (__bridge id)pixels, @"pattern": slot[@"pattern"] ?: @NO}];
    }
    CGImageRef pixels = createSvgImageNano(data, size, slots);
    if (pixels == NULL) return nil;
    NSImage *result = [[NSImage alloc] initWithCGImage:pixels size:size];
    CGImageRelease(pixels);
    return result;
}

NSImage * _Nullable renderPreparedImage(NSData * _Nonnull data, CGSize size, NSColor *backgroundColor, CGFloat scale) {
    CGImageRef pixels = createPreparedSvgImage(data, size, backgroundColor.CGColor, scale);
    if (pixels == NULL) return nil;
    NSImage *result = [[NSImage alloc] initWithCGImage:pixels size:size];
    CGImageRelease(pixels);
    return result;
}

NSImage * _Nullable drawSvgImage(NSData * _Nonnull data, CGSize size, NSColor *backgroundColor, NSColor *foregroundColor, CGFloat canvasScale, bool opaque) {
    CGImageRef pixels = createSvgImage(data, size, backgroundColor.CGColor, foregroundColor.CGColor, canvasScale, opaque);
    if (pixels == NULL) return nil;
    NSImage *result = [[NSImage alloc] initWithCGImage:pixels size:size];
    CGImageRelease(pixels);
    return result;
}
