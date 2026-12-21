#import <AppKit/AppKit.h>

@interface TGInputTextAttribute : NSObject
@property (nonatomic,strong,readonly) NSString * _Nonnull name;
@property (nonatomic,strong,readonly) id _Nonnull value;
-(id _Nonnull)initWithName:(NSString * _Nonnull)name value:(id _Nonnull)value;
@end

@interface TGInputTextTag : NSTextAttachment

@property (nonatomic, readonly) int64_t uniqueId;
@property (nonatomic, strong, readonly) id _Nonnull attachment;

@property (nonatomic,strong, readonly) TGInputTextAttribute * _Nonnull attribute;

-(instancetype _Nonnull)initWithUniqueId:(int64_t)uniqueId attachment:(id _Nonnull)attachment attribute:(TGInputTextAttribute * _Nonnull)attribute;

@end

@interface TGInputTextEmojiHolder : NSTextAttachment

@property (nonatomic, readonly) int64_t uniqueId;
@property (nonatomic, strong, readonly) NSString * _Nonnull emoji;
@property (nonatomic, assign, readonly) NSRect rect;

@property (nonatomic,strong, readonly) TGInputTextAttribute * _Nonnull attribute;

-(instancetype _Nonnull)initWithUniqueId:(int64_t)uniqueId emoji:(NSString * _Nonnull)emoji rect:(NSRect)rect attribute:(TGInputTextAttribute * _Nonnull)attribute;
@end

@interface TGInputTextTagAndRange : NSObject

@property (nonatomic, strong, readonly) TGInputTextTag * _Nonnull tag;
@property (nonatomic) NSRange range;

- (instancetype _Nonnull)initWithTag:(TGInputTextTag * _Nonnull)tag range:(NSRange)range;

@end
