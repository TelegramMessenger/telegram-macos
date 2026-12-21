

#import <Foundation/Foundation.h>

@interface CalendarUtils : NSObject

@property (class, nonatomic, readonly) NSInteger yearForNoYear;
+ (BOOL) isYearHidden:(NSInteger)year;

+ (BOOL) isSameDate:(NSDate*)d1 date:(NSDate*)d2 checkDay:(BOOL)checkDay;
+ (NSInteger) lastDayOfTheMonth:(NSDate *)date;
+ (NSDate*) monthDay:(NSInteger)day date:(NSDate *)date;
@end
