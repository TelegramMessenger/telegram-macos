/*
 * This is the source code of Telegram for iOS v. 1.1
 * It is licensed under GNU GPL v. 2 or later.
 * You should have received a copy of the license in this archive (see LICENSE).
 *
 * Copyright Peter Iakovlev, 2013.
 */

#import <Foundation/Foundation.h>


@interface DateUtils : NSObject

+ (NSString *)stringForMessageListDate:(int)date;
+ (NSString *)stringForLastSeen:(int)date;
+ (NSString *)stringForRelativeLastSeen:(int)date;
+ (void)setDateLocalizationFunc:(NSString* (^)(NSString *key))localizationF;
+ (BOOL)uses12hFormat;
+ (BOOL)monthFirst;
+ (NSString *)dateSeparator;
@end

NSString * NSLocalized(NSString * key, NSString *comment);
