#import <Foundation/Foundation.h>
#include "DocumentException.h"

bool document_catch_exception(void (^body)(void)) {
    @try {
        body();
        return true;
    } @catch (NSException *exception) {
        return false;
    }
}
