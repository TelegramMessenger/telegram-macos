#import "MacMedia.h"
#import <dlfcn.h>

NSDictionary<NSString *, NSString *> *audioTags(AVURLAsset *asset) {
    
    __block NSString *artistName = @"";
    __block NSString *fallbackArtistName = @"";
    __block NSString *songName = @"";

    [asset.availableMetadataFormats enumerateObjectsUsingBlock:^(NSString *obj, NSUInteger idx, BOOL *stop) {
        
        NSArray *metadata = [asset metadataForFormat:obj];
        
        for (AVMutableMetadataItem *metaItem in metadata) {
            if([metaItem.identifier isEqualToString:AVMetadataIdentifierID3MetadataLeadPerformer]) {
                artistName = (NSString *) metaItem.value;
            } else if([metaItem.identifier isEqualToString:AVMetadataIdentifierID3MetadataTitleDescription]) {
                songName = (NSString *) metaItem.value;
            } else if([metaItem.identifier isEqualToString:AVMetadataIdentifieriTunesMetadataArtist]) {
                if (artistName.length == 0)
                    artistName = (NSString *) metaItem.value;
            } else if([metaItem.identifier isEqualToString:AVMetadataIdentifieriTunesMetadataSongName]) {
                songName = (NSString *) metaItem.value;
            } else if([metaItem.identifier isEqualToString:AVMetadataIdentifierQuickTimeUserDataArtist]) {
                if (artistName.length == 0)
                    artistName = (NSString *) metaItem.value;
            } else if([metaItem.identifier isEqualToString:AVMetadataIdentifierQuickTimeUserDataTrackName]) {
                songName = (NSString *)metaItem.value;
            } else if([metaItem.identifier isEqualToString:AVMetadataCommonIdentifierArtist]) {
                if (artistName.length == 0)
                    artistName = (NSString *) metaItem.value;
            } else if([metaItem.identifier isEqualToString:AVMetadataCommonIdentifierTitle]) {
                songName = (NSString *) metaItem.value;
            } else if([metaItem.identifier hasSuffix:@"aART"]) {
                if (fallbackArtistName.length == 0)
                    fallbackArtistName = (NSString *)metaItem.value;
            } else if([metaItem.identifier hasSuffix:@"wrt"]) {
                if (fallbackArtistName.length == 0)
                    fallbackArtistName = (NSString *)metaItem.value;
            } else if([metaItem.identifier hasSuffix:@"nam"]) {
                songName = (NSString *)metaItem.value;
            }
            
        }
        
        if(artistName.length > 0 && songName.length > 0)
            *stop = YES;
        
    }];
    
    return @{@"performer":artistName.length > 0 ? artistName : fallbackArtistName,@"title":songName};
}


typedef OSStatus (*CMTimebaseCreateFn)(CFAllocatorRef, CMClockRef, CMTimebaseRef *);

static CMTimebaseCreateFn getCreateTimebaseFunc(void) {
    static CMTimebaseCreateFn cachedFunc = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // Try new API first (macOS 12+)
        cachedFunc = (CMTimebaseCreateFn)dlsym(RTLD_DEFAULT, "CMTimebaseCreateWithSourceClock");
        if (cachedFunc == NULL) {
            // Fall back to old API
            cachedFunc = (CMTimebaseCreateFn)dlsym(RTLD_DEFAULT, "CMTimebaseCreateWithMasterClock");
        }
    });
    return cachedFunc;
}

CMTimebaseRef createTimebaseWithClock(CMClockRef clock) {
    CMTimebaseRef timebase = NULL;
    CMTimebaseCreateFn createFunc = getCreateTimebaseFunc();
    if (createFunc != NULL) {
        createFunc(kCFAllocatorDefault, clock, &timebase);
    }
    return timebase;
}

CMTimebaseRef createTimebase(void) {
    return createTimebaseWithClock(CMClockGetHostTimeClock());
}
