#import "ObjcUtils.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <dlfcn.h>

@implementation ObjcUtils

+ (NSString *)_youtubeVideoIdFromText:(NSString *)text originalUrl:(NSString *)originalUrl startTime:(NSTimeInterval *)startTime {
    if ([text hasPrefix:@"http://www.youtube.com/watch?v="] || [text hasPrefix:@"https://www.youtube.com/watch?v="] || [text hasPrefix:@"http://m.youtube.com/watch?v="] || [text hasPrefix:@"https://m.youtube.com/watch?v="])
    {
        NSRange range1 = [text rangeOfString:@"?v="];
        bool match = true;
        for (NSInteger i = range1.location + range1.length; i < (NSInteger)text.length; i++)
        {
            unichar c = [text characterAtIndex:i];
            if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '=' || c == '&' || c == '#'))
            {
                match = false;
                break;
            }
        }
        
        if (match)
        {
            NSString *videoId = nil;
            NSRange ampRange = [text rangeOfString:@"&"];
            NSRange hashRange = [text rangeOfString:@"#"];
            if (ampRange.location != NSNotFound || hashRange.location != NSNotFound)
            {
                NSInteger location = MIN(ampRange.location, hashRange.location);
                videoId = [text substringWithRange:NSMakeRange(range1.location + range1.length, location - range1.location - range1.length)];
            }
            else
            videoId = [text substringFromIndex:range1.location + range1.length];
            
            if (videoId.length != 0)
            return videoId;
        }
    }
    else if ([text hasPrefix:@"http://youtu.be/"] || [text hasPrefix:@"https://youtu.be/"] || [text hasPrefix:@"http://www.youtube.com/embed/"] || [text hasPrefix:@"https://www.youtube.com/embed/"])
    {
        NSString *suffix = @"";
        
        NSMutableArray *prefixes = [NSMutableArray arrayWithArray:@
                                    [
                                     @"http://youtu.be/",
                                     @"https://youtu.be/",
                                     @"http://www.youtube.com/embed/",
                                     @"https://www.youtube.com/embed/"
                                     ]];
        
        while (suffix.length == 0 && prefixes.count > 0)
        {
            NSString *prefix = prefixes.firstObject;
            if ([text hasPrefix:prefix])
            {
                suffix = [text substringFromIndex:prefix.length];
                break;
            }
            else
            {
                [prefixes removeObjectAtIndex:0];
            }
        }
        
        NSString *queryString = nil;
        for (int i = 0; i < (int)suffix.length; i++)
        {
            unichar c = [suffix characterAtIndex:i];
            if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '=' || c == '&' || c == '#'))
            {
                if (c == '?')
                {
                    queryString = [suffix substringFromIndex:i + 1];
                    suffix = [suffix substringToIndex:i];
                    break;
                }
                else
                {
                    return nil;
                }
            }
        }
        
        if (startTime != NULL)
        {
            NSMutableDictionary *params = [[NSMutableDictionary alloc] init];
            NSString *queryString = [NSURL URLWithString:originalUrl].query;
            for (NSString *param in [queryString componentsSeparatedByString:@"&"])
            {
                NSArray *components = [param componentsSeparatedByString:@"="];
                if (components.count < 2)
                continue;
                [params setObject:components.lastObject forKey:components.firstObject];
            }
            
            NSString *timeParam = params[@"t"];
            if (timeParam != nil)
            {
                NSTimeInterval position = 0.0;
                if ([timeParam rangeOfString:@"s"].location != NSNotFound)
                {
                    NSString *value;
                    NSUInteger location = 0;
                    for (NSUInteger i = 0; i < timeParam.length; i++)
                    {
                        unichar c = [timeParam characterAtIndex:i];
                        if ((c < '0' || c > '9'))
                        {
                            value = [timeParam substringWithRange:NSMakeRange(location, i - location)];
                            location = i + 1;
                            switch (c)
                            {
                                case 's':
                                position += value.doubleValue;
                                break;
                                
                                case 'm':
                                position += value.doubleValue * 60.0;
                                break;
                                
                                case 'h':
                                position += value.doubleValue * 3600.0;
                                break;
                                
                                default:
                                break;
                            }
                        }
                    }
                }
                else
                {
                    position = timeParam.doubleValue;
                }
                
                *startTime = position;
            }
        }
        
        return suffix;
    }
    
    return nil;
}

+ (NSString *)stringForEmojiHashOfData:(NSData *)data count:(NSInteger)count positionExtractor:(int32_t (^)(uint8_t *, int32_t, int32_t))positionExtractor
{
    if (data.length != 32)
        return @"";
    
    NSArray *emojis = @[ @"😉", @"😍", @"😛", @"😭", @"😱", @"😡", @"😎", @"😴", @"😵", @"😈", @"😬", @"😇", @"😏", @"👮", @"👷", @"💂", @"👶", @"👨", @"👩", @"👴", @"👵", @"😻", @"😽", @"🙀", @"👺", @"🙈", @"🙉", @"🙊", @"💀", @"👽", @"💩", @"🔥", @"💥", @"💤", @"👂", @"👀", @"👃", @"👅", @"👄", @"👍", @"👎", @"👌", @"👊", @"✌️", @"✋️", @"👐", @"👆", @"👇", @"👉", @"👈", @"🙏", @"👏", @"💪", @"🚶", @"🏃", @"💃", @"👫", @"👪", @"👬", @"👭", @"💅", @"🎩", @"👑", @"👒", @"👟", @"👞", @"👠", @"👕", @"👗", @"👖", @"👙", @"👜", @"👓", @"🎀", @"💄", @"💛", @"💙", @"💜", @"💚", @"💍", @"💎", @"🐶", @"🐺", @"🐱", @"🐭", @"🐹", @"🐰", @"🐸", @"🐯", @"🐨", @"🐻", @"🐷", @"🐮", @"🐗", @"🐴", @"🐑", @"🐘", @"🐼", @"🐧", @"🐥", @"🐔", @"🐍", @"🐢", @"🐛", @"🐝", @"🐜", @"🐞", @"🐌", @"🐙", @"🐚", @"🐟", @"🐬", @"🐋", @"🐐", @"🐊", @"🐫", @"🍀", @"🌹", @"🌻", @"🍁", @"🌾", @"🍄", @"🌵", @"🌴", @"🌳", @"🌞", @"🌚", @"🌙", @"🌎", @"🌋", @"⚡️", @"☔️", @"❄️", @"⛄️", @"🌀", @"🌈", @"🌊", @"🎓", @"🎆", @"🎃", @"👻", @"🎅", @"🎄", @"🎁", @"🎈", @"🔮", @"🎥", @"📷", @"💿", @"💻", @"☎️", @"📡", @"📺", @"📻", @"🔉", @"🔔", @"⏳", @"⏰", @"⌚️", @"🔒", @"🔑", @"🔎", @"💡", @"🔦", @"🔌", @"🔋", @"🚿", @"🚽", @"🔧", @"🔨", @"🚪", @"🚬", @"💣", @"🔫", @"🔪", @"💊", @"💉", @"💰", @"💵", @"💳", @"✉️", @"📫", @"📦", @"📅", @"📁", @"✂️", @"📌", @"📎", @"✒️", @"✏️", @"📐", @"📚", @"🔬", @"🔭", @"🎨", @"🎬", @"🎤", @"🎧", @"🎵", @"🎹", @"🎻", @"🎺", @"🎸", @"👾", @"🎮", @"🃏", @"🎲", @"🎯", @"🏈", @"🏀", @"⚽️", @"⚾️", @"🎾", @"🎱", @"🏉", @"🎳", @"🏁", @"🏇", @"🏆", @"🏊", @"🏄", @"☕️", @"🍼", @"🍺", @"🍷", @"🍴", @"🍕", @"🍔", @"🍟", @"🍗", @"🍱", @"🍚", @"🍜", @"🍡", @"🍳", @"🍞", @"🍩", @"🍦", @"🎂", @"🍰", @"🍪", @"🍫", @"🍭", @"🍯", @"🍎", @"🍏", @"🍊", @"🍋", @"🍒", @"🍇", @"🍉", @"🍓", @"🍑", @"🍌", @"🍐", @"🍍", @"🍆", @"🍅", @"🌽", @"🏡", @"🏥", @"🏦", @"⛪️", @"🏰", @"⛺️", @"🏭", @"🗻", @"🗽", @"🎠", @"🎡", @"⛲️", @"🎢", @"🚢", @"🚤", @"⚓️", @"🚀", @"✈️", @"🚁", @"🚂", @"🚋", @"🚎", @"🚌", @"🚙", @"🚗", @"🚕", @"🚛", @"🚨", @"🚔", @"🚒", @"🚑", @"🚲", @"🚠", @"🚜", @"🚦", @"⚠️", @"🚧", @"⛽️", @"🎰", @"🗿", @"🎪", @"🎭", @"🇯🇵", @"🇰🇷", @"🇩🇪", @"🇨🇳", @"🇺🇸", @"🇫🇷", @"🇪🇸", @"🇮🇹", @"🇷🇺", @"🇬🇧", @"1️⃣", @"2️⃣", @"3️⃣", @"4️⃣", @"5️⃣", @"6️⃣", @"7️⃣", @"8️⃣", @"9️⃣", @"0️⃣", @"🔟", @"❗️", @"❓", @"♥️", @"♦️", @"💯", @"🔗", @"🔱", @"🔴", @"🔵", @"🔶", @"🔷" ];
    
    uint8_t bytes[32];
    [data getBytes:bytes length:32];
    
    NSString *result = @"";
    for (int32_t i = 0; i < count; i++)
    {
        int32_t position = positionExtractor(bytes, i, (int32_t)emojis.count);
        NSString *emoji = emojis[position];
        result = [result stringByAppendingString:emoji];
    }
    
    return result;
}

+(NSString *)callEmojies:(NSData *)keySha256 {
    return [self stringForEmojiHashOfData:keySha256 count:4 positionExtractor:^int32_t(uint8_t *bytes, int32_t i, int32_t count) {
        int offset = i * 8;
        int64_t num = (((int64_t)bytes[offset] & 0x7F) << 56) | (((int64_t)bytes[offset+1] & 0xFF) << 48) | (((int64_t)bytes[offset+2] & 0xFF) << 40) | (((int64_t)bytes[offset+3] & 0xFF) << 32) | (((int64_t)bytes[offset+4] & 0xFF) << 24) | (((int64_t)bytes[offset+5] & 0xFF) << 16) | (((int64_t)bytes[offset+6] & 0xFF) << 8) | (((int64_t)bytes[offset+7] & 0xFF));
        return num % count;
    }];
}

@end

double mappingRange(double x, double in_min, double in_max, double out_min, double out_max) {
    double slope = 1.0 * (out_max - out_min) / (in_max - in_min);
    return out_min + slope * (x - in_min);
}

NSArray<NSString *> *cut_long_message(NSString *message, int max_length) {
    
    NSMutableArray *parts = [NSMutableArray array];
    
    int inc = max_length;
    
    if (message.length < max_length) {
        return @[message];
    }
    
    @try {
        for (int i = 0; i < message.length; i += inc)
        {
            
            inc = max_length;
            
            int length = MIN(max_length, (int)message.length - i);
            
            NSString *substring = [message substringWithRange:NSMakeRange(i, length)];
            
            NSUInteger (^giveup)(NSCharacterSet *symbol) = ^NSUInteger(NSCharacterSet *symbol) {
                
                NSUInteger index = NSNotFound;
                
                for (int j = (int)substring.length ; j > 0; j --) {
                    
                    if([[substring substringWithRange:NSMakeRange(j-1, 1)] rangeOfCharacterFromSet:symbol].location != NSNotFound) {
                        index = j;
                        break;
                    }
                }
                
                return index;
            };
            
            
            NSUInteger (^giveupString)(NSString *symbol) = ^NSUInteger(NSString *symbol) {
                
                NSUInteger index = NSNotFound;
                
                for (int j = (int)substring.length ; j > 0; j --) {
                    NSString *sub = [substring substringWithRange:NSMakeRange(MAX(0, j-(int)symbol.length), symbol.length)];
                    if([sub rangeOfString:symbol].location != NSNotFound) {
                        index = j;
                        break;
                    }
                }
                
                return index;
            };
            
            
            NSArray<NSCharacterSet *> *csets = @[[NSCharacterSet newlineCharacterSet],[NSCharacterSet whitespaceCharacterSet]];
            
            NSUInteger index = substring.length;
            
            if(index >= max_length) {
                
                NSUInteger idx = giveupString(@"\n\n");
                if (idx != NSNotFound) {
                    index = idx;
                } else {
                    for (NSCharacterSet *set in csets) {
                        NSUInteger idx = giveup(set);
                        if(idx != NSNotFound) {
                            index = idx;
                            break;
                        }
                    }
                }
            }
            
            substring = [substring substringWithRange:NSMakeRange(0, index)];
            
            inc = (int) substring.length;
            
            if (substring.length != 0) {
                [parts addObject:substring];
            }
            
        }
    } @catch (NSException *exception) {
        
        [parts removeAllObjects];
        
        for (NSUInteger i = 0; i < message.length; i += max_length)
        {
            NSString *substring = [message substringWithRange:NSMakeRange(i, MIN(max_length, message.length - i))];
            if (substring.length != 0) {
                
                [parts addObject:substring];
                
            }
            
        }
        
        return parts;
    }
    
    return parts;
}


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
