#import "ObjcUtils.h"
#import <CommonCrypto/CommonCrypto.h>
#import <AVFoundation/AVFoundation.h>
#import <Carbon/Carbon.h>
#import <Accelerate/Accelerate.h>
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

@implementation OpenWithObject

-(id)initWithFullname:(NSString *)fullname app:(NSURL *)app icon:(NSImage *)icon {
    if(self = [super init]) {
        _fullname = fullname;
        _app = app;
        _icon = icon;
    }
    
    return self;
}


@end

@implementation ObjcUtils

    
+(NSCursor * __nullable)windowResizeNorthWestSouthEastCursor {
    NSCursor *cursor = [[NSCursor class] performSelector:@selector(_windowResizeNorthWestSouthEastCursor)];
    return cursor;
}
  
+(NSCursor * __nullable)windowResizeNorthEastSouthWestCursor {
    NSCursor *cursor = [[NSCursor class] performSelector:@selector(_windowResizeNorthEastSouthWestCursor)];
    return cursor;
}

+ (NSData *)dataFromHexString:(NSString *)string
{
    string = [string lowercaseString];
    NSMutableData *data= [NSMutableData new];
    unsigned char whole_byte;
    char byte_chars[3] = {'\0','\0','\0'};
    int i = 0;
    int length = string.length;
    while (i < length-1) {
        char c = [string characterAtIndex:i++];
        if (c < '0' || (c > '9' && c < 'a') || c > 'f')
            continue;
        byte_chars[0] = c;
        byte_chars[1] = [string characterAtIndex:i++];
        whole_byte = strtol(byte_chars, NULL, 16);
        [data appendBytes:&whole_byte length:1];
    }
    return data;
}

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

            NSString *domainPattern = @"(?<![@.%/=,?-])(?<![[\\p{L}\\p{N}\\p{M}_]&&[^\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}]])(?!(?:this|self|ctx|super|cls|window|document|global|module|exports|props|state|config|data|obj|args|req|res|err|opts|options|e)\\.(?:dev|store|cloud|blog|live|gg|by|kz)(?![[\\p{L}\\p{N}\\p{M}_]&&[^\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}]]|-|\\.[[\\p{L}\\p{N}\\p{M}_]&&[^\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}]]))[[\\p{Ll}\\p{Lo}\\p{N}\\p{M}]&&[^\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}]](?:(?:[[\\p{Ll}\\p{Lo}\\p{N}\\p{M}]&&[^\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}]]|-)*[[\\p{Ll}\\p{Lo}\\p{N}\\p{M}]&&[^\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}]])?(?:\\.[[\\p{Ll}\\p{Lo}\\p{N}\\p{M}]&&[^\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}]](?:(?:[[\\p{Ll}\\p{Lo}\\p{N}\\p{M}]&&[^\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}]]|-)*[[\\p{Ll}\\p{Lo}\\p{N}\\p{M}]&&[^\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}]])?)*\\.(?:dev|store|cloud|blog|live|gg|by|kz)(?![[\\p{L}\\p{N}\\p{M}_]&&[^\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}]]|-|\\.[[\\p{L}\\p{N}\\p{M}_]&&[^\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}]])(?::[0-9]{1,5}(?![[\\p{L}\\p{N}\\p{M}_]&&[^\\p{Han}\\p{Hiragana}\\p{Katakana}\\p{Hangul}]]))?(?:[/?#][^\\s　-ヿ㐀-鿿＀-￯<>\"“”‘’«»]*[^\\s　-ヿ㐀-鿿＀-￯.,;:!?)\\]}\"\\'<>“”‘’«»…])?";
            NSRegularExpression *domainRegex = [NSRegularExpression regularExpressionWithPattern:domainPattern options:0 error:&error];
            if (error) {
                NSLog(@"Error creating regex: %@", error.localizedDescription);
            } else {
                [domainRegex enumerateMatchesInString:text options:0 range:NSMakeRange(0, text.length) usingBlock:^(NSTextCheckingResult *match, __unused NSMatchingFlags flags, __unused BOOL *stop) {
                    @try {
                        NSRange range = match.range;
                        // A domain inside a URL with a scheme (slack://open?x&foo.dev, slack://open#foo.dev) is part of that URL:
                        // supported schemes are already linked whole by NSDataDetector, unsupported ones stay plain text.
                        // The scan stops at the end of the preceding URL: whitespace, an unmatched closing bracket or CJK / full-width text (https://a.com，foo.dev).
                        NSMutableCharacterSet *urlEnd = [NSMutableCharacterSet whitespaceAndNewlineCharacterSet];
                        [urlEnd addCharactersInString:@"）"];
                        // CJK punctuation ends the URL, CJK letters inside a query (slack://open?x=猫&foo.dev) do not.
                        [urlEnd addCharactersInRange:NSMakeRange(0x3000, 0x303F - 0x3000 + 1)];
                        [urlEnd addCharactersInRange:NSMakeRange(0xFF00, 0xFFEF - 0xFF00 + 1)];
                        NSRange tokenStart = [text rangeOfCharacterFromSet:urlEnd options:NSBackwardsSearch range:NSMakeRange(0, range.location)];
                        NSUInteger tokenFrom = tokenStart.location == NSNotFound ? 0 : NSMaxRange(tokenStart);
                        NSRange scheme = [text rangeOfString:@"://" options:NSBackwardsSearch range:NSMakeRange(tokenFrom, range.location - tokenFrom)];
                        if (scheme.location != NSNotFound) {
                            // A ")" with no "(" before it ends the URL only when the URL itself is wrapped in brackets: (slack://x?a)&foo.dev.
                            // Otherwise it is part of the query (slack://x?a)&foo.dev stays plain).
                            BOOL wrapped = [text rangeOfString:@"(" options:0 range:NSMakeRange(tokenFrom, scheme.location - tokenFrom)].location != NSNotFound;
                            NSInteger depth = 0;
                            BOOL urlEnded = NO;
                            for (NSUInteger k = NSMaxRange(scheme); k < range.location && !urlEnded; k++) {
                                unichar c = [text characterAtIndex:k];
                                if (c == '(') depth++;
                                else if (c == ')' && depth-- == 0 && wrapped) urlEnded = YES;
                            }
                            if (!urlEnded) {
                                return;
                            }
                        }
                        // A match inside a complete link that starts earlier (https://a.com?q=(a)&foo.dev) is part of that link.
                        for (NSValue *value in results) {
                            NSRange existing = value.rangeValue;
                            if (existing.location < range.location && NSMaxRange(existing) >= NSMaxRange(range)) {
                                return;
                            }
                        }
                        NSIndexSet *covered = [results indexesOfObjectsPassingTest:^BOOL(NSValue *value, __unused NSUInteger index, __unused BOOL *innerStop) {
                            NSRange existing = value.rangeValue;
                            return existing.location >= range.location && NSMaxRange(existing) <= NSMaxRange(range);
                        }];
                        [results removeObjectsAtIndexes:covered];
                        [results addObject:[NSValue valueWithRange:range]];
                    } @catch (NSException *exception) {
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

+ (void) fillAppByUrl:(NSURL*)url bundle:(NSString**)bundle name:(NSString**)name version:(NSString**)version icon:(NSImage**)icon {
    NSBundle *b = [NSBundle bundleWithURL:url];
    if (b) {
        NSString *path = [url path];
        *name = [[NSFileManager defaultManager] displayNameAtPath: path];
        if (!*name) *name = (NSString*)[b objectForInfoDictionaryKey:@"CFBundleDisplayName"];
        if (!*name) *name = (NSString*)[b objectForInfoDictionaryKey:@"CFBundleName"];
        if (*name) {
            *bundle = [b bundleIdentifier];
            if (bundle) {
                *version = (NSString*)[b objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
                *icon = [[NSWorkspace sharedWorkspace] iconForFile: path];
                if (*icon && [*icon isValid]) [*icon setSize: CGSizeMake(16., 16.)];
                return;
            }
        }
    }
    *bundle = *name = *version = nil;
    *icon = nil;
}

+(NSArray<OpenWithObject *> *)appsForFileUrl:(NSString *)fileUrl {

    NSArray *appsList = (__bridge NSArray*)LSCopyApplicationURLsForURL((__bridge CFURLRef)[NSURL fileURLWithPath:fileUrl], kLSRolesAll);
    NSMutableDictionary *data = [NSMutableDictionary dictionaryWithCapacity:16];
    int fullcount = 0;
    for (id app in appsList) {
        if (fullcount > 15) break;
        
        NSString *bundle = nil, *name = nil, *version = nil;
        NSImage *icon = nil;
        [ObjcUtils fillAppByUrl:(NSURL*)app bundle:&bundle name:&name version:&version icon:&icon];
        if (bundle && name) {
            NSString *key = [[NSArray arrayWithObjects:bundle, name, nil] componentsJoinedByString:@"|"];
            if (!version) version = @"";
            
            NSMutableDictionary *versions = (NSMutableDictionary*)[data objectForKey:key];
            if (!versions) {
                versions = [NSMutableDictionary dictionaryWithCapacity:2];
                [data setValue:versions forKey:key];
            }
            if (![versions objectForKey:version]) {
                [versions setValue:[NSArray arrayWithObjects:name, icon, app, nil] forKey:version];
                ++fullcount;
            }
        }
    }
    
    
    NSMutableArray *apps = [NSMutableArray arrayWithCapacity:fullcount];
    for (id key in data) {
        NSMutableDictionary *val = (NSMutableDictionary*)[data objectForKey:key];
        for (id ver in val) {
            NSArray *app = (NSArray*)[val objectForKey:ver];
            
            NSString *fullname = (NSString*)[app objectAtIndex:0], *version = (NSString*)ver;
            BOOL showVersion = ([val count] > 1);
            if (!showVersion) {
                NSError *error = NULL;
                NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"^\\d+\\.\\d+\\.\\d+(\\.\\d+)?$" options:NSRegularExpressionCaseInsensitive error:&error];
                showVersion = ![regex numberOfMatchesInString:version options:NSMatchingWithoutAnchoringBounds range:NSMakeRange(0,[version length])];
            }
            if (showVersion) fullname = [[NSArray arrayWithObjects:fullname, @" (", version, @")", nil] componentsJoinedByString:@""];
            OpenWithObject *a = [[OpenWithObject alloc] initWithFullname:fullname app:app[2] icon:app[1]];
            
            [apps addObject:a];
        }
    }
    
    
    return apps;
}
    
+ (NSArray<NSString *> *)getEmojiFromString:(NSString *)string {
    
    __block NSMutableDictionary *temp = [NSMutableDictionary dictionary];
    
    
    [string enumerateSubstringsInRange: NSMakeRange(0, [string length]) options:NSStringEnumerationByComposedCharacterSequences usingBlock:
     ^(NSString *substring, NSRange substringRange, NSRange enclosingRange, BOOL *stop){
         
         const unichar hs = [substring characterAtIndex: 0];
         
         
         // surrogate pair
         if (0xd800 <= hs && hs <= 0xdbff) {
             if (substring.length > 1) {
                 unichar ls = [substring characterAtIndex:1];
                 int uc = ((hs - 0xd800) * 0x400) + (ls - 0xdc00) + 0x10000;
                 if (0x1d000 <= uc && uc <= 129300) {
                     
                     [temp setObject:substring forKey:@(uc)];
                 }
             }
         } else if (substring.length > 1) {
             const unichar ls = [substring characterAtIndex:1];
             if (ls == 0x20e3 || ls == 65039) {
                 [temp setObject:substring forKey:@(ls)];
             }
             
         } else {
             // non surrogate
             if (0x2100 <= hs && hs <= 0x27ff) {
                 [temp setObject:substring forKey:@(hs)];
             } else if (0x2B05 <= hs && hs <= 0x2b07) {
                 [temp setObject:substring forKey:@(hs)];
             } else if (0x2934 <= hs && hs <= 0x2935) {
                 [temp setObject:substring forKey:@(hs)];
             } else if (0x3297 <= hs && hs <= 0x3299) {
                 [temp setObject:substring forKey:@(hs)];
             } else if (hs == 0xa9 || hs == 0xae || hs == 0x303d || hs == 0x3030 || hs == 0x2b55 || hs == 0x2b1c || hs == 0x2b1b || hs == 0x2b50) {
                 [temp setObject:substring forKey:@(hs)];
             }
         }
         
     }];
    
    return [temp allValues];
    
}

+(NSArray<NSNumber *> *)bufferList:(CMSampleBufferRef)sampleBuffer {
    
    
    CMBlockBufferRef blockBuffer = nil;
    AudioBufferList audioBufferList;
   
    uint32_t numSamplesInBuffer = (uint32_t)CMSampleBufferGetNumSamples(sampleBuffer);

    CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sampleBuffer, NULL, &audioBufferList, sizeof(audioBufferList), NULL, NULL, kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, NULL );
    
    
    NSMutableArray<NSNumber *> *list = [[NSMutableArray alloc] init];
    
    for (uint32_t bufferCount = 0; bufferCount < audioBufferList.mNumberBuffers; bufferCount++)
    {
        int16_t *samples = (int16_t *)audioBufferList.mBuffers[bufferCount].mData;
        for (int i = 0; i < numSamplesInBuffer; i++) {
            int16_t sample = samples[i];
            if (sample < 0) {
                sample = -sample;
            }
            
            [list addObject:[[NSNumber alloc] initWithInt:sample]];

        }
        
    }
    if (blockBuffer)
        CFRelease(blockBuffer);
    
    return list;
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
    
    


+ (void)printViews:(NSView *)containerView {
    [self printViews:containerView j:0];
}

+ (void)printViews:(NSView *)containerView j:(int)j {
    for (id c in containerView.subviews) {
        NSString *string = @"";
        for(int i = 0; i < j; i++) {
            string = [string stringByAppendingString:@"  "];
        }
        NSLog(@"%@ %@", string, NSStringFromClass([c class]));
        if([c respondsToSelector:@selector(subviews)]) {
            [self printViews:c j:j + 1];
        }
    }
}

+(NSString *) md5:(NSString *)string {
    const char *cStr = [string UTF8String];
    unsigned char digest[16];
    CC_MD5( cStr, (int) strlen(cStr), digest ); // This is the md5 call
    
    NSMutableString *output = [NSMutableString stringWithCapacity:CC_MD5_DIGEST_LENGTH * 2];
    
    for(int i = 0; i < CC_MD5_DIGEST_LENGTH; i++)
        [output appendFormat:@"%02x", digest[i]];
    
    return [NSString stringWithFormat:@"%@", output];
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
    

+(NSOpenPanel *)openPanel {
    return [NSOpenPanel openPanel];
}
    
+(NSSavePanel *)savePanel {
    return [NSSavePanel savePanel];
}

+(NSEvent *)scrollEvent:(NSEvent *)from {
    CGWheelCount wheelCount = 1; // 1 for Y-only, 2 for Y-X, 3 for Y-X-Z

    CGEventRef cgEvent = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitLine, wheelCount, from.deltaY, from.deltaX);
    
    // You can post the CGEvent to the event stream to have it automatically sent to the window under the cursor
    CGEventPost(kCGHIDEventTap, cgEvent);
    
    NSEvent *theEvent = [NSEvent eventWithCGEvent:cgEvent];
    CFRelease(cgEvent);

    return theEvent;
}

+(NSString *)callEmojies:(NSData *)keySha256 {
    return [self stringForEmojiHashOfData:keySha256 count:4 positionExtractor:^int32_t(uint8_t *bytes, int32_t i, int32_t count) {
        int offset = i * 8;
        int64_t num = (((int64_t)bytes[offset] & 0x7F) << 56) | (((int64_t)bytes[offset+1] & 0xFF) << 48) | (((int64_t)bytes[offset+2] & 0xFF) << 40) | (((int64_t)bytes[offset+3] & 0xFF) << 32) | (((int64_t)bytes[offset+4] & 0xFF) << 24) | (((int64_t)bytes[offset+5] & 0xFF) << 16) | (((int64_t)bytes[offset+6] & 0xFF) << 8) | (((int64_t)bytes[offset+7] & 0xFF));
        return num % count;
    }];
}

+(NSString * __nonnull)randomCallsEmoji {
    
    NSArray *emojis = @[ @"😉", @"😍", @"😛", @"😭", @"😱", @"😡", @"😎", @"😴", @"😵", @"😈", @"😬", @"😇", @"😏", @"👮", @"👷", @"💂", @"👶", @"👨", @"👩", @"👴", @"👵", @"😻", @"😽", @"🙀", @"👺", @"🙈", @"🙉", @"🙊", @"💀", @"👽", @"💩", @"🔥", @"💥", @"💤", @"👂", @"👀", @"👃", @"👅", @"👄", @"👍", @"👎", @"👌", @"👊", @"✌️", @"✋️", @"👐", @"👆", @"👇", @"👉", @"👈", @"🙏", @"👏", @"💪", @"🚶", @"🏃", @"💃", @"👫", @"👪", @"👬", @"👭", @"💅", @"🎩", @"👑", @"👒", @"👟", @"👞", @"👠", @"👕", @"👗", @"👖", @"👙", @"👜", @"👓", @"🎀", @"💄", @"💛", @"💙", @"💜", @"💚", @"💍", @"💎", @"🐶", @"🐺", @"🐱", @"🐭", @"🐹", @"🐰", @"🐸", @"🐯", @"🐨", @"🐻", @"🐷", @"🐮", @"🐗", @"🐴", @"🐑", @"🐘", @"🐼", @"🐧", @"🐥", @"🐔", @"🐍", @"🐢", @"🐛", @"🐝", @"🐜", @"🐞", @"🐌", @"🐙", @"🐚", @"🐟", @"🐬", @"🐋", @"🐐", @"🐊", @"🐫", @"🍀", @"🌹", @"🌻", @"🍁", @"🌾", @"🍄", @"🌵", @"🌴", @"🌳", @"🌞", @"🌚", @"🌙", @"🌎", @"🌋", @"⚡️", @"☔️", @"❄️", @"⛄️", @"🌀", @"🌈", @"🌊", @"🎓", @"🎆", @"🎃", @"👻", @"🎅", @"🎄", @"🎁", @"🎈", @"🔮", @"🎥", @"📷", @"💿", @"💻", @"☎️", @"📡", @"📺", @"📻", @"🔉", @"🔔", @"⏳", @"⏰", @"⌚️", @"🔒", @"🔑", @"🔎", @"💡", @"🔦", @"🔌", @"🔋", @"🚿", @"🚽", @"🔧", @"🔨", @"🚪", @"🚬", @"💣", @"🔫", @"🔪", @"💊", @"💉", @"💰", @"💵", @"💳", @"✉️", @"📫", @"📦", @"📅", @"📁", @"✂️", @"📌", @"📎", @"✒️", @"✏️", @"📐", @"📚", @"🔬", @"🔭", @"🎨", @"🎬", @"🎤", @"🎧", @"🎵", @"🎹", @"🎻", @"🎺", @"🎸", @"👾", @"🎮", @"🃏", @"🎲", @"🎯", @"🏈", @"🏀", @"⚽️", @"⚾️", @"🎾", @"🎱", @"🏉", @"🎳", @"🏁", @"🏇", @"🏆", @"🏊", @"🏄", @"☕️", @"🍼", @"🍺", @"🍷", @"🍴", @"🍕", @"🍔", @"🍟", @"🍗", @"🍱", @"🍚", @"🍜", @"🍡", @"🍳", @"🍞", @"🍩", @"🍦", @"🎂", @"🍰", @"🍪", @"🍫", @"🍭", @"🍯", @"🍎", @"🍏", @"🍊", @"🍋", @"🍒", @"🍇", @"🍉", @"🍓", @"🍑", @"🍌", @"🍐", @"🍍", @"🍆", @"🍅", @"🌽", @"🏡", @"🏥", @"🏦", @"⛪️", @"🏰", @"⛺️", @"🏭", @"🗻", @"🗽", @"🎠", @"🎡", @"⛲️", @"🎢", @"🚢", @"🚤", @"⚓️", @"🚀", @"✈️", @"🚁", @"🚂", @"🚋", @"🚎", @"🚌", @"🚙", @"🚗", @"🚕", @"🚛", @"🚨", @"🚔", @"🚒", @"🚑", @"🚲", @"🚠", @"🚜", @"🚦", @"⚠️", @"🚧", @"⛽️", @"🎰", @"🗿", @"🎪", @"🎭", @"🇯🇵", @"🇰🇷", @"🇩🇪", @"🇨🇳", @"🇺🇸", @"🇫🇷", @"🇪🇸", @"🇮🇹", @"🇷🇺", @"🇬🇧", @"1️⃣", @"2️⃣", @"3️⃣", @"4️⃣", @"5️⃣", @"6️⃣", @"7️⃣", @"8️⃣", @"9️⃣", @"0️⃣", @"🔟", @"❗️", @"❓", @"♥️", @"♦️", @"💯", @"🔗", @"🔱", @"🔴", @"🔵", @"🔶", @"🔷" ];
    
    return emojis[arc4random() % emojis.count];
}

+(NSSize)gifDimensionSize:(NSString *)path {
    
    NSSize size = NSMakeSize(0, 0);
    
    NSInputStream *stream = [[NSInputStream alloc] initWithURL:[NSURL fileURLWithPath:path]];
    
    [stream open];
    
    uint8_t *buffer = (uint8_t *)malloc(3);
    NSUInteger length = [stream read:buffer maxLength:3]; // header
    
    NSData *headerData = [NSData dataWithBytesNoCopy:buffer length:length freeWhenDone:YES];
    
    
    NSString *g = [[NSString alloc] initWithData:headerData encoding:NSUTF8StringEncoding];
    
    if([g isEqualToString:@"GIF"]) {
        [stream read:buffer maxLength:3]; // skip gif version
        
        
        
        unsigned short width = 0;
        unsigned short height = 0;
        
        uint8_t wb[2];
        length = [stream read:wb maxLength:2];
        if(length > 0) {
            memcpy(&width, wb, 2);
        }
        
        uint8_t hb[2];
        length = [stream read:hb maxLength:2];
        if(length > 0) {
            memcpy(&height, hb, 2);
        }
        
        
        size = NSMakeSize(width, height);
        
    }
    
    [stream close];
    
    
    
    return size;
}

+(int)colorMask:(int)idValue mainId:(int)mainId {
    
    __block int colorMask = 0;
    
    
    static NSMutableDictionary *cacheColorIds;
    
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cacheColorIds = [[NSMutableDictionary alloc] init];
    });
    
    
    if(cacheColorIds[@(idValue)]) {
        colorMask = [cacheColorIds[@(idValue)] intValue];
    } else {
        const int numColors = 8;
        
        if(idValue != -1) {
            char buf[16];
            
            snprintf(buf, 16, "%d%d", idValue, mainId);
            
            unsigned char digest[CC_MD5_DIGEST_LENGTH];
            CC_MD5(buf, (unsigned) strlen(buf), digest);
            colorMask = ABS(digest[ABS(idValue % 16)]) % numColors;
        } else {
            colorMask = -1;
        }
        
        cacheColorIds[@(idValue)] = @(colorMask);
    }
    
    return colorMask;
    
    
}

//NSImage *TGIdenticonImage(NSData *data, CGSize size)
//{
//    
//    uint8_t bits[128];
//    memset(bits, 0, 128);
//    
//    [data getBytes:bits length:MIN(128, data.length)];
//    
//    static CGColorRef colors[6];
//    
//    //int ptr = 0;
//    
//    static dispatch_once_t onceToken;
//    dispatch_once(&onceToken, ^
//                  {
//                      static const int textColors[] =
//                      {
//                          0xffffff,
//                          0xd5e6f3,
//                          0x2d5775,
//                          0x2f99c9
//                      };
//                      
//                      for (int i = 0; i < 4; i++)
//                      {
//                          int rgbValue = textColors[i];
//                          NSColor *color = [NSColor colorWithDeviceRed:((float)((rgbValue & 0xFF0000) >> 16))/255.0 green:((float)((rgbValue & 0xFF00) >> 8))/255.0 blue:((float)(rgbValue & 0xFF))/255.0 alpha:1.0];
//                          colors[i] = CGColorRetain(color.CGColor);
//                      }
//                  });
//    
//    
//    CGContextRef context = CGBitmapContextCreate(NULL, size.width, size.height, 8, 0,CGColorSpaceCreateDeviceRGB(),kCGImageAlphaPremultipliedLast);
//    
//    int bitPointer = 0;
//    
//    float rectSize = floorf(size.width / 8.0f);
//    
//    for (int iy = 7; iy >= 0; iy--)
//    {
//        for (int ix = 0; ix < 8; ix++)
//        {
//            int32_t byteValue = get_bits(bits, bitPointer, 2);
//            bitPointer += 2;
//            int colorIndex = ABS(byteValue) % 4;
//            
//            
//            CGContextSetFillColorWithColor(context, colors[colorIndex]);
//            CGContextFillRect(context, CGRectMake(ix * rectSize, iy * rectSize, rectSize, rectSize));
//        }
//    }
//    
//    
//    CGImageRef cgImage = CGBitmapContextCreateImage(context);
//    
//    
//    
//    NSImage *image = [[NSImage alloc] initWithCGImage:cgImage size:size];
//    
//    CGContextRelease(context);
//    CGImageRelease(cgImage);
//    
//    return image;
//}


NSImage *TGIdenticonImage(NSData *data, NSData *additionalData, CGSize size)
{
    uint8_t bits[128];
    memset(bits, 0, 128);
    
    uint8_t additionalBits[256 * 8];
    memset(additionalBits, 0, 256 * 8);
    
    [data getBytes:bits length:MIN((NSUInteger)128, data.length)];
    [additionalData getBytes:additionalBits length:MIN((NSUInteger)256, additionalData.length)];
    
    static CGColorRef colors[6];
    
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^
                  {
                      static const int textColors[] =
                      {
                          0xffffff,
                          0xd5e6f3,
                          0x2d5775,
                          0x2f99c9
                      };
                      
                      for (int i = 0; i < 4; i++)
                      {
                          int rgbValue = textColors[i];
                        NSColor *color = [NSColor colorWithDeviceRed:((float)((rgbValue & 0xFF0000) >> 16))/255.0 green:((float)((rgbValue & 0xFF00) >> 8))/255.0 blue:((float)(rgbValue & 0xFF))/255.0 alpha:1.0];

                          colors[i] = CGColorRetain(color.CGColor);
                      }
                  });
    
    CGContextRef context = CGBitmapContextCreate(NULL, size.width, size.height, 8, 0,CGColorSpaceCreateDeviceRGB(),kCGImageAlphaPremultipliedLast);
    
    CGContextSetFillColorWithColor(context, colors[0]);
    CGContextFillRect(context, CGRectMake(0.0f, 0.0f, size.width, size.height));
    
    if (additionalData == nil) {
        int bitPointer = 0;
        
        CGFloat rectSize = size.width / 8.0f;
        
        for (int iy = 0; iy < 8; iy++)
        {
            for (int ix = 0; ix < 8; ix++)
            {
                int32_t byteValue = get_bits(bits, bitPointer, 2);
                bitPointer += 2;
                int colorIndex = ABS(byteValue) % 4;
                
                CGContextSetFillColorWithColor(context, colors[colorIndex]);
                
                CGRect rect = CGRectMake(ix * rectSize, iy * rectSize, rectSize, rectSize);
                if (size.width > 200) {
                    rect.origin.x = ceil(rect.origin.x);
                    rect.origin.y = ceil(rect.origin.y);
                    rect.size.width = ceil(rect.size.width);
                    rect.size.height = ceil(rect.size.height);
                }
                CGContextFillRect(context, rect);
            }
        }
    } else {
        int bitPointer = 0;
        
        CGFloat rectSize = size.width / 12.0f;
        
        for (int iy = 0; iy < 12; iy++)
        {
            for (int ix = 0; ix < 12; ix++)
            {
                int32_t byteValue = 0;
                if (bitPointer < 128) {
                    byteValue = get_bits(bits, bitPointer, 2);
                } else {
                    byteValue = get_bits(additionalBits, bitPointer - 128, 2);
                }
                bitPointer += 2;
                int colorIndex = ABS(byteValue) % 4;
                
                CGContextSetFillColorWithColor(context, colors[colorIndex]);
                
                CGRect rect = CGRectMake(ix * rectSize, iy * rectSize, rectSize, rectSize);
                if (size.width > 200) {
                    rect.origin.x = ceil(rect.origin.x);
                    rect.origin.y = ceil(rect.origin.y);
                    rect.size.width = ceil(rect.size.width);
                    rect.size.height = ceil(rect.size.height);
                }
                CGContextFillRect(context, rect);
            }
        }
    }
    
    CGImageRef cgImage = CGBitmapContextCreateImage(context);
    
    NSImage *image = [[NSImage alloc] initWithCGImage:cgImage size:size];
    
    CGContextRelease(context);
    CGImageRelease(cgImage);
    
    return image;

}


static int32_t get_bits(uint8_t const *bytes, unsigned int bitOffset, unsigned int numBits)
{
    uint8_t const *data = bytes;
    numBits = (unsigned int)pow(2, numBits) - 1; //this will only work up to 32 bits, of course
    data += bitOffset / 8;
    bitOffset %= 8;
    return (*((int*)data) >> bitOffset) & numBits;
}

double mappingRange(double x, double in_min, double in_max, double out_min, double out_max) {
    double slope = 1.0 * (out_max - out_min) / (in_max - in_min);
    return out_min + slope * (x - in_min);
}

+(NSArray<NSString *> *)notificationTones:(NSString *)def {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray *list = [[NSMutableArray alloc] init];
    NSPredicate *fltr = [NSPredicate predicateWithFormat:@"self ENDSWITH '.aiff'"];
    
    [list addObject:@"DefaultSoundName"];
    
    [list addObject:@"NotificationSettingsToneNone"];
    
    NSString *homeSoundsPath = [NSHomeDirectory() stringByAppendingString:@"/Library/Sounds"];
    NSArray *dirContents = [fm contentsOfDirectoryAtPath:homeSoundsPath error:nil];
    [list addObjectsFromArray:[dirContents filteredArrayUsingPredicate:fltr]];
    
    dirContents = [fm contentsOfDirectoryAtPath:@"/Library/Sounds" error:nil];
    [list addObjectsFromArray:[dirContents filteredArrayUsingPredicate:fltr]];
    
    dirContents = [fm contentsOfDirectoryAtPath:@"/Network/Library/Sounds" error:nil];
    [list addObjectsFromArray:[dirContents filteredArrayUsingPredicate:fltr]];
    
    dirContents = [fm contentsOfDirectoryAtPath:@"/System/Library/Sounds" error:nil];
    [list addObjectsFromArray:[dirContents filteredArrayUsingPredicate:fltr]];
    
    
    
    for (int i = 0; i < list.count; i++) {
        list[i] = [list[i] stringByDeletingPathExtension];
    }
    
    return [list sortedArrayUsingComparator:^NSComparisonResult(NSString * obj1, NSString * obj2) {
        if([obj2 isEqualToString:def]) {
            return NSOrderedDescending;
        }
        
        return NSOrderedSame;
        
    }];
    
}


+(NSString *)youtubeIdentifier:(NSString *)url {
    
    NSError *error = NULL;
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"(?<=youtube.com/watch\\?v=)([-a-zA-Z0-9_]+)|(?<=youtu.be/)([-a-zA-Z0-9_]+)"
                                              options:NSRegularExpressionCaseInsensitive
                                                error:&error];
    
    NSTextCheckingResult *match = [regex firstMatchInString:url options:0 range:NSMakeRange(0, [url length])];
    if (match) {
        NSRange videoIDRange = [match rangeAtIndex:0];
        return [url substringWithRange:videoIDRange];
    }
    
    return nil;
}

@end



#import <sys/xattr.h>
#import <sys/stat.h>

@implementation NSFileManager (Extension)


+ (NSString *)xattrStringValueForKey:(NSString *)key atURL:(NSURL *)URL
{
    NSString *value = nil;
    const char *keyName = key.UTF8String;
    const char *filePath = URL.fileSystemRepresentation;
    
    ssize_t bufferSize = getxattr(filePath, keyName, NULL, 0, 0, 0);
    
    if (bufferSize != -1) {
        char *buffer = malloc(bufferSize+1);
        
        if (buffer) {
            getxattr(filePath, keyName, buffer, bufferSize, 0, 0);
            buffer[bufferSize] = '\0';
            value = [NSString stringWithUTF8String:buffer];
            free(buffer);
        }
    }
    return value;
}

+ (BOOL)setXAttrStringValue:(NSString *)value forKey:(NSString *)key atURL:(NSURL *)URL
{
    int failed = setxattr(URL.fileSystemRepresentation, key.UTF8String, value.UTF8String, value.length, 0, 0);
    return (failed == 0);
}

@end

@implementation NSMutableAttributedString(Extension)
//
//-(void)detectBoldColorInStringWithFont:(NSFont *)font  {
//    [self detectBoldColorInStringWithFont:font string:[self.string copy]];
//}
//
//-(void)detectBoldColorInStringWithFont:(NSFont *)font string:(NSString *)string {
//    NSRange range;
//    
//    NSUInteger offset = 0;
//    
//    while ((range = [string rangeOfString:@"**" options:0 range:NSMakeRange(offset, string.length - offset)]).location != NSNotFound) {
//        
//        
//        
//        offset = range.location + range.length;
//        
//        
//        range = [string rangeOfString:@"**" options:0 range:NSMakeRange(offset, string.length - offset)];
//        
//        if(range.location != NSNotFound) {
//            [self addAttribute:NSFontAttributeName value:font range:NSMakeRange(offset, range.location - offset)];
//            
//            offset+= (range.location - offset) + range.length;
//            
//        }
//        
//        
//    }
//    
//    while ((range = [self.string rangeOfString:@"**"]).location != NSNotFound) {
//        [self replaceCharactersInRange:range withString:@""];
//    }
//}


@end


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


@implementation NSData (TG)

- (NSString *)stringByEncodingInHex
{
    const unsigned char *dataBuffer = (const unsigned char *)[self bytes];
    if (dataBuffer == NULL)
        return [NSString string];
    
    NSUInteger dataLength  = [self length];
    NSMutableString *hexString  = [NSMutableString stringWithCapacity:(dataLength * 2)];
    
    for (int i = 0; i < (int)dataLength; ++i)
        [hexString appendString:[[NSString stringWithFormat:@"%02lx ", (unsigned long)dataBuffer[i]] uppercaseString]];
    
    return [hexString substringToIndex:hexString.length - 1];
}

@end

BOOL isEnterEventObjc(NSEvent *theEvent) {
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


int colorIndexForUid(int32_t uid, int32_t myUserId)
{
    static const int numColors = 8;
    
    int colorIndex = 0;
    
    char buf[16];
    snprintf(buf, 16, "%d%d", (int)uid, (int)myUserId);
    unsigned char digest[CC_MD5_DIGEST_LENGTH];
    CC_MD5(buf, (CC_LONG)strlen(buf), digest);
    colorIndex = ABS(digest[ABS(uid % 16)]) % numColors;
    
    return colorIndex;
}
inline int64_t TGPeerIdFromChannelId(int32_t channelId) {
    return ((int64_t)INT32_MIN) * 2 - ((int64_t)channelId);
}

inline int colorIndexForGroupId(int64_t groupId)
{
    static const int numColors = 4;
    
    int colorIndex = 0;
    
    char buf[16];
    snprintf(buf, 16, "%lld", groupId);
    unsigned char digest[CC_MD5_DIGEST_LENGTH];
    CC_MD5(buf, (CC_LONG)strlen(buf), digest);
    colorIndex = ABS(digest[ABS(groupId % 16)]) % numColors;
    
    return colorIndex;
}

/*
 Sorry guys there was a code which caused a crash on text input
 */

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

NSEvent * __nullable createScrollWheelEvent() {
    CGEventRef upEvent = CGEventCreateScrollWheelEvent(
                                                       NULL,
                                                       kCGScrollEventUnitPixel,
                                                       1, 0, 0 );
    NSEvent *event = [NSEvent eventWithCGEvent:upEvent];
    CFRelease(upEvent);
    return event;
}


static inline CGSize fitSize(CGSize size, CGSize maxSize)
{
    if (size.width < 1)
        size.width = 1;
    if (size.height < 1)
        size.height = 1;
    
    if (size.width > maxSize.width)
    {
        size.height = floor((size.height * maxSize.width / size.width));
        size.width = maxSize.width;
    }
    if (size.height > maxSize.height)
    {
        size.width = floor((size.width * maxSize.height / size.height));
        size.height = maxSize.height;
    }
    return size;
}


CGImageRef TGBlurredAlphaImage(CGImageRef source, CGSize size, CGFloat scale)
{
    
    CGSize fittedSize = fitSize(size, CGSizeMake(90, 90));
    
    const struct { int width, height; } blurredContextSize = { (int)fittedSize.width, (int)fittedSize.height };
    const struct { int width, height; } targetContextSize = { (int)(size.width * scale), (int)(size.height * scale)};
    
    size_t blurredBytesPerRow = ((4 * (int)blurredContextSize.width) + 15) & (~15);
    size_t targetBytesPerRow = ((4 * (int)targetContextSize.width) + 15) & (~15);
    
    void *blurredMemory = malloc((int)(blurredBytesPerRow * blurredContextSize.height));
    memset(blurredMemory, 0, blurredBytesPerRow * blurredContextSize.height);
    void *targetMemory = malloc((int)(targetBytesPerRow * targetContextSize.height));
    
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGBitmapInfo bitmapInfo = kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host;
    
    CGContextRef blurredContext = CGBitmapContextCreate(blurredMemory, (int)blurredContextSize.width, (int)blurredContextSize.height, 8, blurredBytesPerRow, colorSpace, bitmapInfo);
    CGContextRef targetContext = CGBitmapContextCreate(targetMemory, (int)targetContextSize.width, (int)targetContextSize.height, 8, targetBytesPerRow, colorSpace, bitmapInfo);
    
    CGColorSpaceRelease(colorSpace);
    
    
    CGContextTranslateCTM(blurredContext, blurredContextSize.width / 2.0f, blurredContextSize.height / 2.0f);
    CGContextScaleCTM(blurredContext, 1.0f, -1.0f);
    CGContextTranslateCTM(blurredContext, -blurredContextSize.width / 2.0f, -blurredContextSize.height / 2.0f);
    CGContextSetInterpolationQuality(blurredContext, kCGInterpolationLow);
    
    CGContextDrawImage(blurredContext, CGRectMake(6, 6, blurredContextSize.width - 12, blurredContextSize.height - 12), source);
    
    vImage_Buffer srcBuffer;
    srcBuffer.width = blurredContextSize.width;
    srcBuffer.height = blurredContextSize.height;
    srcBuffer.rowBytes = blurredBytesPerRow;
    srcBuffer.data = blurredMemory;
    
    {
        vImage_Buffer dstBuffer;
        dstBuffer.width = blurredContextSize.width;
        dstBuffer.height = blurredContextSize.height;
        dstBuffer.rowBytes = blurredBytesPerRow;
        dstBuffer.data = targetMemory;
        
        int boxSize = (int)(0.02f * 100);
        boxSize = boxSize - (boxSize % 2) + 1;
        
        vImageBoxConvolve_ARGB8888(&srcBuffer, &dstBuffer, NULL, 0, 0, boxSize, boxSize, NULL, kvImageEdgeExtend);
        vImageBoxConvolve_ARGB8888(&dstBuffer, &srcBuffer, NULL, 0, 0, boxSize, boxSize, NULL, kvImageEdgeExtend);
    }
    
    vImage_Buffer dstBuffer;
    dstBuffer.width = targetContextSize.width;
    dstBuffer.height = targetContextSize.height;
    dstBuffer.rowBytes = targetBytesPerRow;
    dstBuffer.data = targetMemory;
    
    vImageScale_ARGB8888(&srcBuffer, &dstBuffer, NULL, kvImageDoNotTile);
    
    CGContextRelease(blurredContext);
    free(blurredMemory);
    
    CGImageRef bitmapImage = CGBitmapContextCreateImage(targetContext);
    CGContextRelease(targetContext);
    free(targetMemory);

    return bitmapImage;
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

#pragma mark - Glass Effect Appearance Override

#import <objc/runtime.h>
#import <objc/message.h>

@implementation GlassEffectAppearanceContainer

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _lumaMin = 0.0;
        _lumaMax = 1.0;
    }
    return self;
}

@end

static GlassEffectAppearanceContainer *findTopmostGlassAppearanceContainer(NSView *view, int depth) {
    if (depth > 16 || view == nil) {
        return nil;
    }
    if ([view isKindOfClass:[GlassEffectAppearanceContainer class]]) {
        return (GlassEffectAppearanceContainer *)view;
    }
    if (view.superview != nil) {
        return findTopmostGlassAppearanceContainer(view.superview, depth + 1);
    }
    return nil;
}

static void (*original_backdropLayerDidChangeLuma)(NSView *, SEL, CALayer *, double) = NULL;
static void replacement_backdropLayerDidChangeLuma(NSView *self, SEL selector, CALayer *layer, double luma) {
    GlassEffectAppearanceContainer *container = findTopmostGlassAppearanceContainer(self, 0);
    if (container != nil) {
        luma = MIN(MAX(luma, container.lumaMin), container.lumaMax);
    }
    if (original_backdropLayerDidChangeLuma != NULL) {
        original_backdropLayerDidChangeLuma(self, selector, layer, luma);
    }
}

static NSArray<NSString *> *collectSubviewClassNames(NSView *view, int depth, NSMutableSet<NSString *> *seen) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    if (depth > 16 || view == nil) {
        return out;
    }
    NSString *className = NSStringFromClass([view class]);
    if (![seen containsObject:className]) {
        [seen addObject:className];
        [out addObject:[NSString stringWithFormat:@"%@ (depth %d)", className, depth]];
    }
    for (NSView *sub in view.subviews) {
        [out addObjectsFromArray:collectSubviewClassNames(sub, depth + 1, seen)];
    }
    return out;
}

NSArray<NSString *> * __nonnull dumpGlassEffectViewSubviewClasses(void) {
    if (@available(macOS 26.0, *)) {
        Class glassClass = NSClassFromString(@"NSGlassEffectView");
        if (glassClass == nil) {
            return @[@"NSGlassEffectView class not found"];
        }
        NSView *probe = [[glassClass alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];

        NSView *host = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
        host.wantsLayer = YES;
        [host addSubview:probe];

        // Force layout to populate internal subviews
        [probe layoutSubtreeIfNeeded];

        NSMutableSet<NSString *> *seen = [NSMutableSet set];
        NSArray<NSString *> *names = collectSubviewClassNames(probe, 0, seen);

        NSMutableArray<NSString *> *result = [NSMutableArray array];
        [result addObject:@"=== NSGlassEffectView subview class hierarchy ==="];
        [result addObjectsFromArray:names];
        [result addObject:@""];
        [result addObject:@"=== Methods on each unique class containing 'luma', 'backdrop', or 'effective' ==="];

        for (NSString *className in seen) {
            Class cls = NSClassFromString(className);
            if (cls == nil) continue;
            unsigned int count = 0;
            Method *methods = class_copyMethodList(cls, &count);
            for (unsigned int i = 0; i < count; i++) {
                SEL sel = method_getName(methods[i]);
                NSString *selName = NSStringFromSelector(sel);
                NSString *lower = [selName lowercaseString];
                if ([lower containsString:@"luma"] || [lower containsString:@"backdrop"] || [lower containsString:@"effective"] || [lower containsString:@"appearance"]) {
                    const char *typeEncoding = method_getTypeEncoding(methods[i]);
                    [result addObject:[NSString stringWithFormat:@"  [%@] %@  (%s)", className, selName, typeEncoding]];
                }
            }
            free(methods);
        }

        return result;
    }
    return @[@"macOS 26+ required"];
}

void registerGlassEffectOverrides(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        if (@available(macOS 26.0, *)) {
            // Discover internal classes used by NSGlassEffectView at runtime
            Class glassClass = NSClassFromString(@"NSGlassEffectView");
            if (glassClass == nil) {
                NSLog(@"[GlassEffectOverride] NSGlassEffectView class not found");
                return;
            }

            NSView *probe = [[glassClass alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
            NSView *host = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 200, 200)];
            host.wantsLayer = YES;
            [host addSubview:probe];
            [probe layoutSubtreeIfNeeded];

            // Find any subview class that responds to backdropLayer:didChangeLuma:
            SEL targetSelector = NSSelectorFromString([@"backdropLayer" stringByAppendingString:@":didChangeLuma:"]);

            __block Class backdropClass = nil;
            void (^__block walk)(NSView *) = ^(NSView *view) {
                if (backdropClass != nil) return;
                if ([view respondsToSelector:targetSelector]) {
                    backdropClass = [view class];
                    return;
                }
                for (NSView *sub in view.subviews) {
                    walk(sub);
                }
            };
            walk(probe);

            if (backdropClass == nil) {
                NSLog(@"[GlassEffectOverride] No backdrop view responding to %@ found", NSStringFromSelector(targetSelector));
                return;
            }

            Method method = class_getInstanceMethod(backdropClass, targetSelector);
            if (method == NULL) {
                NSLog(@"[GlassEffectOverride] Method not found on %@", NSStringFromClass(backdropClass));
                return;
            }

            const char *typeEncoding = method_getTypeEncoding(method);
            NSLog(@"[GlassEffectOverride] Found backdrop class: %@, type encoding: %s", NSStringFromClass(backdropClass), typeEncoding);

            original_backdropLayerDidChangeLuma = (void (*)(NSView *, SEL, CALayer *, double))method_getImplementation(method);
            class_replaceMethod(backdropClass, targetSelector, (IMP)&replacement_backdropLayerDidChangeLuma, typeEncoding);

            NSLog(@"[GlassEffectOverride] Successfully swizzled backdropLayer:didChangeLuma: on %@", NSStringFromClass(backdropClass));
        }
    });
}
