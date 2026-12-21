#include "DateUtils.h"

static NSString* (^localizationFunc)(NSString *key);

void setDateLocalizationFunc(NSString* (^localizationF)(NSString *key)) {
    localizationFunc = localizationF;
}

NSString * NSLocalized(NSString * key, NSString *comment) {
    if (localizationFunc != nil) {
        return localizationFunc(key);
    } else {
        return NSLocalizedString(key, comment);
    }
}

static bool value_dateHas12hFormat = false;

static NSString *value_agoMinutes() {
    return [NSLocalized(@"Time.agoMinutes", nil) stringByReplacingOccurrencesOfString:@"{date}" withString:@"%d"];
};
static NSString *value_agoMinute() {
    return [NSLocalized(@"Time.agoMinute", nil) stringByReplacingOccurrencesOfString:@"{date}" withString:@"%d"];
};
static NSString *value_agoHours() {
    return [NSLocalized(@"Time.agoHours", nil) stringByReplacingOccurrencesOfString:@"{date}" withString:@"%d"];
};
static NSString *value_agoHour() {
    return [NSLocalized(@"Time.agoHour", nil) stringByReplacingOccurrencesOfString:@"{date}" withString:@"%d"];
};

static NSString *value_today() {
    return NSLocalized(@"Time.today", @"");
};
static NSString *value_yesterday() {
    return NSLocalized(@"Time.yesterday", @"");
};
static NSString *value_at() {
    return NSLocalized(@"Time.at", @"");
};

static char value_date_separator = '.';
static bool value_monthFirst = false;

static bool DateUtilsInitialized = false;
static void initializeDateUtils()
{
    NSDateFormatter *dateFormatter = [[NSDateFormatter alloc] init];
    [dateFormatter setLocale:[NSLocale currentLocale]];
    [dateFormatter setDateStyle:NSDateFormatterNoStyle];
    [dateFormatter setTimeStyle:NSDateFormatterMediumStyle];
    NSTimeZone *timeZone = [NSTimeZone localTimeZone];
    [dateFormatter setTimeZone:timeZone];
    NSString *dateString = [dateFormatter stringFromDate:[NSDate date]];
    NSRange amRange = [dateString rangeOfString:[dateFormatter AMSymbol]];
    NSRange pmRange = [dateString rangeOfString:[dateFormatter PMSymbol]];
    value_dateHas12hFormat = !(amRange.location == NSNotFound && pmRange.location == NSNotFound);
    
    dateString = [NSDateFormatter dateFormatFromTemplate:@"MdY" options:0 locale:[NSLocale currentLocale]];
    if ([dateString rangeOfString:@"."].location != NSNotFound)
    {
        value_date_separator = '.';
    }
    else if ([dateString rangeOfString:@"/"].location != NSNotFound)
    {
        value_date_separator = '/';
    }
    else if ([dateString rangeOfString:@"-"].location != NSNotFound)
    {
        value_date_separator = '-';
    }
    
    if ([dateString rangeOfString:[NSString stringWithFormat:@"M%cd", value_date_separator]].location != NSNotFound)
    {
        value_monthFirst = true;
    }
    

    
    DateUtilsInitialized = true;
}

static inline bool dateHas12hFormat()
{
    if (!DateUtilsInitialized)
        initializeDateUtils();
    
    return value_dateHas12hFormat;
}

static inline NSString *weekdayNameShort(int number)
{
    if (!DateUtilsInitialized)
        initializeDateUtils();
    
    if (number < 0)
        number = 0;
    if (number > 6)
        number = 6;
    
    if (number == 0)
        number = 6;
    else
        number--;
    
    switch (number) {
        case 0:
            return NSLocalized(@"Weekday.ShortMonday", @"");
        case 1:
            return NSLocalized(@"Weekday.ShortTuesday", @"");
        case 2:
            return NSLocalized(@"Weekday.ShortWednesday", @"");
        case 3:
            return NSLocalized(@"Weekday.ShortThursday", @"");
        case 4:
            return NSLocalized(@"Weekday.ShortFriday", @"");
        case 5:
            return NSLocalized(@"Weekday.ShortSaturday", @"");
        case 6:
            return NSLocalized(@"Weekday.ShortSunday", @"");
    }
    return @"";
}

@implementation DateUtils

+ (void)setDateLocalizationFunc:(NSString* (^)(NSString *key))localizationF {
    setDateLocalizationFunc(localizationF);
}

+ (BOOL)uses12hFormat
{
    return dateHas12hFormat();
}

+ (BOOL)monthFirst
{
    if (!DateUtilsInitialized)
        initializeDateUtils();
    return value_monthFirst;
}

+ (NSString *)dateSeparator
{
    if (!DateUtilsInitialized)
        initializeDateUtils();
    return [NSString stringWithFormat:@"%c", value_date_separator];
}

+ (NSString *)stringForMessageListDate:(int)date
{   
    time_t t = date;
    struct tm timeinfo;
    localtime_r(&t, &timeinfo);
    
    time_t t_now;
    time(&t_now);
    struct tm timeinfo_now;
    localtime_r(&t_now, &timeinfo_now);
    
    if (timeinfo.tm_year != timeinfo_now.tm_year)
    {
        if (value_monthFirst)
            return [[NSString alloc] initWithFormat:@"%d%c%d%c%02d", timeinfo.tm_mon + 1, value_date_separator, timeinfo.tm_mday, value_date_separator, timeinfo.tm_year - 100];
        else
            return [[NSString alloc] initWithFormat:@"%d%c%02d%c%02d", timeinfo.tm_mday, value_date_separator, timeinfo.tm_mon + 1, value_date_separator, timeinfo.tm_year - 100];
    }
    else
    {   
        int dayDiff = timeinfo.tm_yday - timeinfo_now.tm_yday;// daysBetween(t_now, t);
        
        if(dayDiff == 0)
        {
            if (dateHas12hFormat())
            {
                if (timeinfo.tm_hour < 12)
                    return [[NSString alloc] initWithFormat:@"%d:%02d AM", timeinfo.tm_hour == 0 ? 12 : timeinfo.tm_hour, timeinfo.tm_min];
                else
                    return [[NSString alloc] initWithFormat:@"%d:%02d PM", (timeinfo.tm_hour - 12 == 0) ? 12 : (timeinfo.tm_hour - 12), timeinfo.tm_min];
            }
            else
                return [[NSString alloc] initWithFormat:@"%02d:%02d", timeinfo.tm_hour, timeinfo.tm_min];
        }
        else if(dayDiff == -1)
            return weekdayNameShort(timeinfo.tm_wday);
        else if(dayDiff == -2) 
            return weekdayNameShort(timeinfo.tm_wday);
        else if(dayDiff > -7 && dayDiff <= -2) 
            return weekdayNameShort(timeinfo.tm_wday);
        /*else if (true || (dayDiff > -180 && dayDiff <= -7))
        {
            if (dialogTimeMonthNameFirst())
                return [[NSString alloc] initWithFormat:@"%@ %d", monthNameGenShort(timeinfo.tm_mon), timeinfo.tm_mday];
            else
                return [[NSString alloc] initWithFormat:@"%d %@", timeinfo.tm_mday, monthNameGenShort(timeinfo.tm_mon)];
        }*/
        else
        {
            if (value_monthFirst)
                return [[NSString alloc] initWithFormat:@"%d%c%d%c%02d", timeinfo.tm_mon + 1, value_date_separator, timeinfo.tm_mday, value_date_separator, timeinfo.tm_year - 100];
            else
                return [[NSString alloc] initWithFormat:@"%d%c%02d%c%02d", timeinfo.tm_mday, value_date_separator, timeinfo.tm_mon + 1, value_date_separator, timeinfo.tm_year - 100];
        }
    }
    
    return nil;
}

+ (NSString *)stringForLastSeen:(int)date
{
    time_t t = date;
    struct tm timeinfo;
    localtime_r(&t, &timeinfo);
    
    time_t t_now;
    time(&t_now);
    struct tm timeinfo_now;
    localtime_r(&t_now, &timeinfo_now);
    
    if (timeinfo.tm_year != timeinfo_now.tm_year)
    {
        if (value_monthFirst)
            return [[NSString alloc] initWithFormat:@"%d%c%d%c%02d", timeinfo.tm_mon + 1, value_date_separator, timeinfo.tm_mday, value_date_separator, timeinfo.tm_year - 100];
        else
            return [[NSString alloc] initWithFormat:@"%d%c%02d%c%02d", timeinfo.tm_mday, value_date_separator, timeinfo.tm_mon + 1, value_date_separator, timeinfo.tm_year - 100];
    }
    else
    {
        int dayDiff = timeinfo.tm_yday - timeinfo_now.tm_yday;
        
        if(dayDiff == 0 || dayDiff == -1)
        {
            if (dateHas12hFormat())
            {
                if (timeinfo.tm_hour < 12)
                    return [[NSString alloc] initWithFormat:@"%@ %@ %d:%02d AM", dayDiff == 0 ? value_today() : value_yesterday(), value_at(), timeinfo.tm_hour == 0 ? 12 : timeinfo.tm_hour, timeinfo.tm_min];
                else
                    return [[NSString alloc] initWithFormat:@"%@ %@ %d:%02d PM", dayDiff == 0 ? value_today() : value_yesterday(), value_at(), (timeinfo.tm_hour - 12 == 0) ? 12 : (timeinfo.tm_hour - 12), timeinfo.tm_min];
            }
            else
                return [[NSString alloc] initWithFormat:@"%@ %@ %02d:%02d", dayDiff == 0 ? value_today() : value_yesterday(), value_at(), timeinfo.tm_hour, timeinfo.tm_min];
        }
        else if (false && dayDiff > -7 && dayDiff <= -2)
        {
            return weekdayNameShort(timeinfo.tm_wday);
        }
        else
        {
            if (value_monthFirst)
                return [[NSString alloc] initWithFormat:@"%d%c%d%c%02d", timeinfo.tm_mon + 1, value_date_separator, timeinfo.tm_mday, value_date_separator, timeinfo.tm_year - 100];
            else
                return [[NSString alloc] initWithFormat:@"%d%c%02d%c%02d", timeinfo.tm_mday, value_date_separator, timeinfo.tm_mon + 1, value_date_separator, timeinfo.tm_year - 100];
        }
    }
    
    return nil;
}

+ (NSString *)stringForRelativeLastSeen:(int)date
{
    time_t t = date;
    struct tm timeinfo;
    localtime_r(&t, &timeinfo);
    
    time_t t_now;
    time(&t_now);
    struct tm timeinfo_now;
    localtime_r(&t_now, &timeinfo_now);
    
    if (timeinfo.tm_year != timeinfo_now.tm_year)
    {
        if (value_monthFirst)
            return [[NSString alloc] initWithFormat:@"%d%c%d%c%02d", timeinfo.tm_mon + 1, value_date_separator, timeinfo.tm_mday, value_date_separator, timeinfo.tm_year - 100];
        else
            return [[NSString alloc] initWithFormat:@"%d%c%02d%c%02d", timeinfo.tm_mday, value_date_separator, timeinfo.tm_mon + 1, value_date_separator, timeinfo.tm_year - 100];
    }
    else
    {
        int dayDiff = timeinfo.tm_yday - timeinfo_now.tm_yday;
        
        int minutesDiff = (int) (t_now - date) / 60;
        int hoursDiff = (int) (t_now - date) / (60 * 60);
        
        if (dayDiff == 0 && hoursDiff <= 23)
        {
            if (minutesDiff < 1)
            {
                return NSLocalized(@"Time.justnow", nil);
            }
            else if (minutesDiff < 60)
            {
                NSString *string = minutesDiff == 1 ? value_agoMinute() : value_agoMinutes();
                return [[NSString alloc] initWithFormat: string, minutesDiff];
            }
            else
            {
                return [[NSString alloc] initWithFormat:hoursDiff == 1 ? value_agoHour() : value_agoHours(), hoursDiff];
            }
        }
        else if (dayDiff == 0 || dayDiff == -1)
        {
            if (dateHas12hFormat())
            {
                if (timeinfo.tm_hour < 12)
                    return [[NSString alloc] initWithFormat:@"%@%s%@ %d:%02d AM", dayDiff == 0 ? @"" : value_yesterday(), dayDiff == 0 ? "" : " ", value_at(), timeinfo.tm_hour == 0 ? 12 : timeinfo.tm_hour, timeinfo.tm_min];
                else
                    return [[NSString alloc] initWithFormat:@"%@%s%@ %d:%02d PM", dayDiff == 0 ? @"" : value_yesterday(), dayDiff == 0 ? "" : " ", value_at(), (timeinfo.tm_hour - 12 == 0) ? 12 : (timeinfo.tm_hour - 12), timeinfo.tm_min];
            }
            else
            {
                return [[NSString alloc] initWithFormat:@"%@%s%@ %02d:%02d", dayDiff == 0 ? @"" : value_yesterday(), dayDiff == 0 ? "" : " ", value_at(), timeinfo.tm_hour, timeinfo.tm_min];
            }
        }
        else
        {
            if (value_monthFirst)
                return [[NSString alloc] initWithFormat:@"%d%c%d%c%02d", timeinfo.tm_mon + 1, value_date_separator, timeinfo.tm_mday, value_date_separator, timeinfo.tm_year - 100];
            else
                return [[NSString alloc] initWithFormat:@"%d%c%02d%c%02d", timeinfo.tm_mday, value_date_separator, timeinfo.tm_mon + 1, value_date_separator, timeinfo.tm_year - 100];
        }
    }
    
    return nil;
}

@end
