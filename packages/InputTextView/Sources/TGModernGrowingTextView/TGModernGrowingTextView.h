#import <Cocoa/Cocoa.h>
#import "TGInputTextTag.h"

extern NSString * _Nonnull const TGCustomLinkAttributeName;
extern NSString * _Nonnull const TGSpoilerAttributeName;
extern NSString * _Nonnull const TGEmojiHolderAttributeName;
extern NSString * _Nonnull const TGQuoteAttributeName;
extern NSString * _Nonnull const QuoteAttributeName;


typedef NS_ENUM(NSInteger, TGTextInputTagId) {
    inputTagIdSpoiler = -1,
    inputTagIdEmojiHolder = -2
};

@class TGModernGrowingTextView;

@interface MarkdownUndoItem : NSObject
@property (nonatomic, strong) NSAttributedString *was;
@property (nonatomic, strong) NSAttributedString *be;
@property (nonatomic, assign) NSRange inRange;
-(id)initWithAttributedString:(NSAttributedString *)was be: (NSAttributedString *)be inRange:(NSRange)inRange;
@end

@protocol TGModernGrowingDelegate <NSObject>

-(void) textViewHeightChanged:(CGFloat)height animated:(BOOL)animated;
-(BOOL) textViewEnterPressed:(NSEvent * __nonnull)event;
-(void) textViewTextDidChange:(NSString * __nonnull)string;
-(void) textViewTextDidChangeSelectedRange:(NSRange)range;
-(BOOL)textViewDidPaste:(NSPasteboard * __nonnull)pasteboard;
-(int)maxCharactersLimit:(TGModernGrowingTextView *)textView;

-(NSSize)textViewSize:(TGModernGrowingTextView *)textView;
-(BOOL)textViewIsTypingEnabled;

@optional
- (BOOL)textViewAllowsReplacementText:(NSString * _Nonnull)replacementText;
- (void)textViewNeedClose:(id __nonnull)textView;
- (BOOL)canTransformInputText;
- (BOOL)supportContinuityCamera;
- (void)responderDidUpdate;
- (void)textViewDidReachedLimit:(id __nonnull)textView;
- (void)makeUrlOfRange: (NSRange)range;
- (void)makeQuoteOfRange: (NSRange)range;
- (BOOL)copyTextWithRTF:(NSAttributedString *)rtf;
- (NSArray<NSTouchBarItemIdentifier> *)textView:(NSTextView *)textView shouldUpdateTouchBarItemIdentifiers:(NSArray<NSTouchBarItemIdentifier> *)identifiers;
@end


void setInputLocalizationFunc(NSString* _Nonnull (^ _Nonnull localizationF)(NSString * _Nonnull key));

@interface TGGrowingTextView : NSTextView<NSServicesMenuRequestor>
@property (nonatomic,weak) id <TGModernGrowingDelegate> __nullable weakd;
@property (nonatomic,weak) TGModernGrowingTextView  * _Nullable weakTextView;
@property (nonatomic,strong) NSColor* _Nonnull selectedTextColor;


@end

@interface TGModernGrowingTextView : NSView<NSServicesMenuRequestor>

-(instancetype)initWithFrame:(NSRect)frameRect unscrollable:(BOOL)unscrollable;

@property (nonatomic,assign) BOOL animates;

@property (nonatomic,assign) int min_height;
@property (nonatomic,assign) int max_height;

@property (nonatomic,assign) BOOL isSingleLine;
@property (nonatomic,assign) BOOL isWhitespaceDisabled;

@property (nonatomic,strong) NSColor* _Nonnull cursorColor;
@property (nonatomic,strong) NSColor* _Nonnull textColor;
@property (nonatomic,strong) NSColor* _Nonnull selectedTextColor;

@property (nonatomic,strong) NSColor* _Nonnull linkColor;
@property (nonatomic,strong) NSFont* _Nonnull textFont;
@property (nonatomic,strong,readonly) TGGrowingTextView* _Nonnull inputView;
@property (nonatomic,strong,readonly) NSScrollView* _Nonnull scroll;


@property (nonatomic,strong, nullable) NSAttributedString *placeholderAttributedString;

-(void)setPlaceholderAttributedString:(NSAttributedString * __nonnull)placeholderAttributedString update:(BOOL)update;

@property (nonatomic,weak) id <TGModernGrowingDelegate> __nullable delegate;

-(int)height;


-(void)update:(BOOL)notify;

-(NSAttributedString * __nonnull)attributedString;
-(void)setAttributedString:(NSAttributedString * __nonnull)attributedString animated:(BOOL)animated;
-(NSString *_Nonnull)string;
-(void)setString:(NSString * __nonnull)string;
-(void)setString:(NSString * __nonnull)string animated:(BOOL)animated;
-(NSRange)selectedRange;
-(void)appendText:(id __nonnull)aString;
-(void)insertText:(id __nonnull)aString replacementRange:(NSRange)replacementRange;
-(void)addInputTextTag:(TGInputTextTag * __nonnull)tag range:(NSRange)range;
-(void)scrollToCursor;

-(void)paste:(id __nonnull)sender;

-(void)setSelectedRange:(NSRange)range;

-(Class __nonnull)_textViewClass;
-(int)_startXPlaceholder;
-(BOOL)_needShowPlaceholder;

- (void)textDidChange:( NSNotification * _Nullable )notification;

-(void)setBackgroundColor:(NSColor * __nonnull)color;

@end
