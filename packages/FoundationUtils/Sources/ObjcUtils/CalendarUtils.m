
#import "CalendarUtils.h"

@implementation CalendarUtils

+ (NSInteger) yearForNoYear {
    return 4;
}

+ (BOOL) isYearHidden:(NSInteger)year {
    return year == 1 || year == self.yearForNoYear;
}

+ (NSCalendar *) gregorianCalendar {
    NSCalendar *cal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
    cal.locale = [NSLocale currentLocale];
    return cal;
}

+ (BOOL) isSameDate:(NSDate*)d1 date:(NSDate*)d2 checkDay:(BOOL)checkDay {
    if(d1 && d2) {
        NSCalendar *cal = [CalendarUtils gregorianCalendar];
        //cal.timeZone = [NSTimeZone timeZoneWithAbbreviation:@"UTC"];
        unsigned unitFlags = NSCalendarUnitDay | NSCalendarUnitYear | NSCalendarUnitMonth;
        NSDateComponents *components = [cal components:unitFlags fromDate:d1];
        NSInteger ry = components.year;
        NSInteger rm = components.month;
        NSInteger rd = components.day;
        components = [cal components:unitFlags fromDate:d2];
        NSInteger ty = components.year;
        NSInteger tm = components.month;
        NSInteger td = components.day;
        return (ry == ty && rm == tm && (rd == td || !checkDay));
    } else {
        return NO;
    }
}


+ (NSDate*) monthDay:(NSInteger)day date:(NSDate *)date {
    NSCalendar *cal = [CalendarUtils gregorianCalendar];
//    cal.timeZone = [NSTimeZone timeZoneWithAbbreviation:@"UTC"];
    unsigned unitFlags = NSCalendarUnitDay| NSCalendarUnitYear | NSCalendarUnitMonth;
    NSDateComponents *components = [cal components:unitFlags fromDate:date];
    NSDateComponents *comps = [[NSDateComponents alloc] init];
    comps.day = day;
    comps.year = components.year;
    comps.month = components.month;
    return [cal dateFromComponents:comps];
}

+ (NSInteger) lastDayOfTheMonth:(NSDate *)date {
    NSCalendar *cal = [CalendarUtils gregorianCalendar];
    NSRange daysRange = [cal rangeOfUnit:NSCalendarUnitDay inUnit:NSCalendarUnitMonth forDate:date];
    return daysRange.length;
}

@end
