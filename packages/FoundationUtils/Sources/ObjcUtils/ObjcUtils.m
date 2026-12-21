#import "ObjcUtils.h"
#import <AVFoundation/AVFoundation.h>
#import <Carbon/Carbon.h>
#import <CoreMedia/CoreMedia.h>
#import <dlfcn.h>
#import <QuartzCore/QuartzCore.h>

void TGDisableLayerActions(CALayer *layer) {
    static NSDictionary *actions;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSNull *disabled = [NSNull null];
        actions = @{@"onOrderIn": disabled, @"sublayers": disabled, @"bounds": disabled, @"frame": disabled, @"background": disabled, @"position": disabled, @"contents": disabled, @"backgroundColor": disabled, @"border": disabled, @"shadowOffset": disabled};
    });
    layer.actions = actions;
    [layer removeAllAnimations];
}

@implementation ObjcUtils

+ (NSArray *)textCheckingResultsForText:(NSString *)text highlightMentions:(bool)highlightMentions highlightTags:(bool)highlightTags highlightCommands:(bool)highlightCommands dotInMention:(bool)dotInMention
{
    bool containsSomething = false;
    
    int length = (int)text.length;
    
    int digitsInRow = 0;
    int schemeSequence = 0;
    int dotSequence = 0;
    
    unichar lastChar = 0;
    
    SEL sel = @selector(characterAtIndex:);
    unichar (*characterAtIndexImp)(id, SEL, NSUInteger) = (typeof(characterAtIndexImp))[text methodForSelector:sel];
    
    for (int i = 0; i < length; i++)
    {
        unichar c = characterAtIndexImp(text, sel, i);
        
        if (highlightMentions && (c == '@'))
        {
            containsSomething = true;
            break;
        }
        if (highlightTags && (c == '#'))
        {
            containsSomething = true;
            break;
        }
        
        if (c >= '0' && c <= '9')
        {
            digitsInRow++;
            if (digitsInRow >= 6)
            {
                containsSomething = true;
                break;
            }
            
            schemeSequence = 0;
            dotSequence = 0;
        }
        else if (!(c != ' ' && digitsInRow > 0))
            digitsInRow = 0;
        
        if (c == ':')
        {
            if (schemeSequence == 0)
                schemeSequence = 1;
            else
                schemeSequence = 0;
        }
        else if (c == '/')
        {
            if (highlightCommands)
            {
                containsSomething = true;
                break;
            }
            
            if (schemeSequence == 2)
            {
                containsSomething = true;
                break;
            }
            
            if (schemeSequence == 1)
                schemeSequence++;
            else
                schemeSequence = 0;
        }
        else if (c == '.')
        {
            if (dotSequence == 0 && lastChar != ' ')
                dotSequence++;
            else
                dotSequence = 0;
        }
        else if (c != ' ' && lastChar == '.' && dotSequence == 1)
        {
            containsSomething = true;
            break;
        }
        else
        {
            dotSequence = 0;
        }
        
        lastChar = c;
    }
    
    if (containsSomething)
    {
        NSError *error = nil;
        static NSDataDetector *dataDetector = nil;
        static dispatch_once_t dataDetectorOnceToken;
        dispatch_once(&dataDetectorOnceToken, ^{
            dataDetector = [NSDataDetector dataDetectorWithTypes:NSTextCheckingTypeLink error:nil];
        });

        NSMutableArray *results = [[NSMutableArray alloc] init];
        @try {
            [dataDetector enumerateMatchesInString:text options:0 range:NSMakeRange(0, text.length) usingBlock:^(NSTextCheckingResult *match, __unused NSMatchingFlags flags, __unused BOOL *stop) {
                @try {
                    NSTextCheckingType type = [match resultType];
                    NSString *scheme = [[[match URL] scheme] lowercaseString];
                    if ((type == NSTextCheckingTypeLink || type == NSTextCheckingTypePhoneNumber) &&
                        ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"] ||
                         [scheme isEqualToString:@"ftp"] || [scheme isEqualToString:@"tg"] ||
                         [scheme isEqualToString:@"mailto"] || scheme == nil))
                    {
                        [results addObject:[NSValue valueWithRange:match.range]];
                    }
                } @catch (NSException *exception) {
                    // Handle any exceptions here
                }
            }];

            // Custom detection for .ton links without schemes using regular expression
            NSString *regexPattern = @"\\b[a-zA-Z0-9.-]+\\.ton\\b";
            NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:regexPattern options:0 error:&error];
            if (error) {
                NSLog(@"Error creating regex: %@", error.localizedDescription);
            } else {
                [regex enumerateMatchesInString:text options:0 range:NSMakeRange(0, text.length) usingBlock:^(NSTextCheckingResult *match, __unused NSMatchingFlags flags, __unused BOOL *stop) {
                    @try {
                        [results addObject:[NSValue valueWithRange:match.range]];
                    } @catch (NSException *exception) {
                        // Handle any exceptions here
                    }
                }];
            }

            // Custom detection for TonConnect deep links (tg://?v=2&... / tc://?v=2&...): they carry the
            // query directly after the scheme with NO host, a form NSDataDetector never matches. The
            // trailing character class stops the match before sentence punctuation.
            NSString *tonConnectPattern = @"\\b(?:tg|tc)://\\?[^\\s]*[^\\s.,;:!?)\\]\"'>]";
            NSRegularExpression *tonConnectRegex = [NSRegularExpression regularExpressionWithPattern:tonConnectPattern options:NSRegularExpressionCaseInsensitive error:&error];
            if (error) {
                NSLog(@"Error creating regex: %@", error.localizedDescription);
            } else {
                [tonConnectRegex enumerateMatchesInString:text options:0 range:NSMakeRange(0, text.length) usingBlock:^(NSTextCheckingResult *match, __unused NSMatchingFlags flags, __unused BOOL *stop) {
                    @try {
                        [results addObject:[NSValue valueWithRange:match.range]];
                    } @catch (NSException *exception) {
                        // Handle any exceptions here
                    }
                }];
            }

        } @catch (NSException *exception) {
            // Handle any exceptions here
        }

        
        
        static NSCharacterSet *characterSet = nil;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^
                      {
                          characterSet = [NSCharacterSet alphanumericCharacterSet];
                      });
        
        if (containsSomething && (highlightMentions || highlightTags || highlightCommands))
        {
            int mentionStart = -1;
            int hashtagStart = -1;
            int commandStart = -1;
            
            unichar previous = 0;
            for (int i = 0; i < length; i++)
            {
                unichar c = characterAtIndexImp(text, sel, i);
                if ((highlightMentions || highlightTags) && commandStart == -1)
                {
                    if (mentionStart != -1)
                    {
                        if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c == '_' || (dotInMention && c == '.'))))
                        {
                            if (i > mentionStart + 1)
                            {
                                NSRange range = NSMakeRange(mentionStart + 1, i - mentionStart - 1);
                                NSRange mentionRange = NSMakeRange(range.location - 1, range.length + 1);
                                
                                unichar mentionStartChar = [text characterAtIndex:mentionRange.location + 1];
                                if (!(mentionRange.length <= 1 || (mentionStartChar >= '0' && mentionStartChar <= '9')))
                                {
                                    [results addObject:[NSValue valueWithRange:mentionRange]];
                                }
                            }
                            mentionStart = -1;
                        }
                    }
                    else if (hashtagStart != -1)
                    {
                        if (c == ' ' || (![characterSet characterIsMember:c] && c != '_'))
                        {
                            if (i > hashtagStart + 1)
                            {
                                NSRange range = NSMakeRange(hashtagStart + 1, i - hashtagStart - 1);
                                NSRange hashtagRange = NSMakeRange(range.location - 1, range.length + 1);
                                
                                [results addObject:[NSValue valueWithRange:hashtagRange]];
                            }
                            hashtagStart = -1;
                        }
                    }
                    
                    if (c == '@')
                    {
                        mentionStart = i;
                    }
                    else if (c == '#')
                    {
                        hashtagStart = i;
                    }
                }
                
                if (highlightCommands && mentionStart == -1 && hashtagStart == -1)
                {
                    if (commandStart != -1 && ![characterSet characterIsMember:c] && c != '@' && c != '_')
                    {
                        if (i - commandStart > 1)
                        {
                            NSRange range = NSMakeRange(commandStart, i - commandStart);
                            [results addObject:[NSValue valueWithRange:range]];
                        }
                        
                        commandStart = -1;
                    }
                    else if (c == '/' && (previous == 0 || previous == ' ' || previous == '\n' || previous == '\t'))
                    {
                        commandStart = i;
                    }
                }
                previous = c;
            }
            
            if (mentionStart != -1 && mentionStart + 1 < length - 1)
            {
                NSRange range = NSMakeRange(mentionStart + 1, length - mentionStart - 1);
                NSRange mentionRange = NSMakeRange(range.location - 1, range.length + 1);
                unichar mentionStartChar = [text characterAtIndex:mentionRange.location + 1];
                if (!(mentionRange.length <= 1 || (mentionStartChar >= '0' && mentionStartChar <= '9')))
                {
                    [results addObject:[NSValue valueWithRange:mentionRange]];
                }
            }
            
            if (hashtagStart != -1 && hashtagStart + 1 < length - 1)
            {
                NSRange range = NSMakeRange(hashtagStart + 1, length - hashtagStart - 1);
                NSRange hashtagRange = NSMakeRange(range.location - 1, range.length + 1);
                [results addObject:[NSValue valueWithRange:hashtagRange]];
            }
            
            if (commandStart != -1 && commandStart + 1 < length)
            {
                NSRange range = NSMakeRange(commandStart, length - commandStart);
                [results addObject:[NSValue valueWithRange:range]];
            }
        }
        
        return results;
    }
    
    return nil;
}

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

+ (NSArray<NSView *> *)findElementsByClass:(NSString *)className inView:(NSView *)view {
    //    [self printViews:view];
    NSArray *array = [self findElementsByClass:className inView:view array:nil];
    return array;
}

+ (NSArray<NSView *> *)findElementsByClass:(NSString *)className inView:(NSView *)view array:(NSMutableArray *)array {
    if(!array)
        array = [[NSMutableArray alloc] init];
    
    for (NSView *viewC in view.subviews) {
        
        //        MTLog(@"viewC.className %@ %@", viewC.className, className);
        
        if([viewC respondsToSelector:@selector(className)] && [viewC.className isEqualToString:className]) {
            [array addObject:viewC];
        }
        
        if([viewC respondsToSelector:@selector(subviews)]) {
            [self findElementsByClass:className inView:viewC array:array];
        }
    }
    return array;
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

NSString * trimMessage(NSString * message) {
    NSString *string = message;
    
    while ([string rangeOfCharacterFromSet:[NSCharacterSet whitespaceCharacterSet]].location == 0 || [string rangeOfString:@"\n"].location == 0) {
        string = [string substringFromIndex:1];
    }
    
    
    while (string.length > 0 && ([string rangeOfCharacterFromSet:[NSCharacterSet whitespaceCharacterSet] options:0 range:NSMakeRange(string.length - 1, 1)].location == string.length-1 || [string rangeOfString:@"\n" options:0 range:NSMakeRange(string.length - 1, 1)].location == string.length-1)) {
        string = [string substringToIndex:string.length - 1];
    }
    
    
    return string;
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


int64_t SystemIdleTime(void) {
    int64_t idlesecs = -1;
    io_iterator_t iter = 0;
    if (IOServiceGetMatchingServices(kIOMasterPortDefault, IOServiceMatching("IOHIDSystem"), &iter) == KERN_SUCCESS) {
        io_registry_entry_t entry = IOIteratorNext(iter);
        if (entry) {
            CFTypeRef obj = IORegistryEntryCreateCFProperty(entry, CFSTR("HIDIdleTime"), kCFAllocatorDefault, 0);
            if (obj) {
                if (CFGetTypeID(obj) == CFNumberGetTypeID()) {
                    int64_t nanoseconds = 0;
                    if (CFNumberGetValue((CFNumberRef)obj, kCFNumberSInt64Type, &nanoseconds)) {
                        idlesecs = (nanoseconds >> 30);
                    }
                }
                CFRelease(obj);
            }
            IOObjectRelease(entry);
        }
        IOObjectRelease(iter);
    }
    
    return idlesecs;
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


static BOOL isEnterEventObjc(NSEvent *theEvent) {
    if (theEvent.type != NSEventTypeKeyDown && theEvent.type != NSEventTypeKeyUp) {
        return NO;
    }
    BOOL isEnter = (theEvent.keyCode == 0x24 || theEvent.keyCode ==  0x4C);
    return isEnter;
}

BOOL isEnterAccessObjc(NSEvent *theEvent, BOOL byCmdEnter) {
    if(isEnterEventObjc(theEvent)) {
        NSUInteger flags = (theEvent.modifierFlags & NSDeviceIndependentModifierFlagsMask);
        return !byCmdEnter ? flags == 0 || flags == 65536 || flags == 2097152 : (theEvent.modifierFlags & NSCommandKeyMask) > 0;
    }
    return NO;
}


NSArray<NSString *> * __nonnull currentAppInputSource()
{
    
    NSMutableArray<NSString *> *inputs = [[NSMutableArray alloc] init];
    
    CFArrayRef inputSourcesList = TISCreateInputSourceList(NULL, false);
    if (inputSourcesList == NULL) {
        return inputs;
    }
    
    CFIndex inputSourcesCount = CFArrayGetCount(inputSourcesList);
    
    for (int i = 0; i < inputSourcesCount; i++) {
        NSArray* list = (__bridge NSArray *)(TISGetInputSourceProperty(CFArrayGetValueAtIndex(inputSourcesList, i), kTISPropertyInputSourceLanguages));
        if ([list count] > 0 && list[0] != nil) {
            [inputs addObject:list[0]];
        }
        
    }
    
    CFRelease(inputSourcesList);
    
    return inputs;
}

NSString * __nonnull currentKeyboardLanguage()
{
    // Get the current keyboard input source
    // Get the current keyboard input source
    TISInputSourceRef currentInputSource = TISCopyCurrentKeyboardInputSource();
    
    // Extract the language code(s) of the input source
    NSArray *languages = (__bridge NSArray *)TISGetInputSourceProperty(currentInputSource, kTISPropertyInputSourceLanguages);
    
    // Release the input source object (since we copied it)
    if (currentInputSource) {
        CFRelease(currentInputSource);
    }
    
    // Get the first language code and create a locale identifier
    if (languages && languages.count > 0) {
        NSString *languageCode = languages[0];
        
        // Get the current region code from the user's settings
        NSString *regionCode = [[NSLocale currentLocale] objectForKey:NSLocaleCountryCode];
        
        // Return the combined locale identifier
        return [NSString stringWithFormat:@"%@-%@", languageCode, regionCode];
    }
    
    return @"Unknown";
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

typedef int CGSConnectionID;
typedef int CGSWindowID;
typedef void *CGSRegionRef;

typedef CGSConnectionID (*CGSMainConnectionIDFn)(void);
typedef CGError (*CGSNewRegionWithRectFn)(const CGRect *, CGSRegionRef *);
typedef CGError (*CGSSetWindowCaptureExcludeShapeFn)(CGSConnectionID, CGSWindowID, CGSRegionRef);
typedef void (*CGSReleaseRegionFn)(CGSRegionRef);

BOOL setWindowCaptureExclusion(NSWindow *window, CGRect rect, BOOL exclude) {
    static CGSMainConnectionIDFn _CGSMainConnectionID = NULL;
    static CGSNewRegionWithRectFn _CGSNewRegionWithRect = NULL;
    static CGSSetWindowCaptureExcludeShapeFn _CGSSetWindowCaptureExcludeShape = NULL;
    static CGSReleaseRegionFn _CGSReleaseRegion = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        _CGSMainConnectionID = dlsym(RTLD_DEFAULT, "CGSMainConnectionID");
        _CGSNewRegionWithRect = dlsym(RTLD_DEFAULT, "CGSNewRegionWithRect");
        _CGSSetWindowCaptureExcludeShape = dlsym(RTLD_DEFAULT, "CGSSetWindowCaptureExcludeShape");
        _CGSReleaseRegion = dlsym(RTLD_DEFAULT, "CGSReleaseRegion");
    });

    if (!_CGSMainConnectionID || !_CGSNewRegionWithRect || !_CGSSetWindowCaptureExcludeShape || !_CGSReleaseRegion) {
        return NO;
    }

    CGSConnectionID cid = _CGSMainConnectionID();
    CGSWindowID wid = (CGSWindowID)window.windowNumber;

    if (!exclude) {
        CGError err = _CGSSetWindowCaptureExcludeShape(cid, wid, NULL);
        return err == kCGErrorSuccess;
    }

    CGSRegionRef regionOut;
    CGError err = _CGSNewRegionWithRect(&rect, &regionOut);
    if (err != kCGErrorSuccess) {
        return NO;
    }

    err = _CGSSetWindowCaptureExcludeShape(cid, wid, regionOut);
    _CGSReleaseRegion(regionOut);

    return err == kCGErrorSuccess;
}

