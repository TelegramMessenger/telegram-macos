#include <assert.h>
#include "nanosvg.c"

int main(void) {
    SvgSetNativeAllocationLimit(0);
    NSVGparser *parser = nsvg__createParser();
    assert(parser != NULL);
    nsvg__moveTo(parser, 0, 0);
    nsvg__lineTo(parser, 1, 1);
    nsvg__lineTo(parser, 2, 2);
    assert(parser->npts == 7 && parser->cpts == 8);
    SvgSetNativeAllocationLimit(sizeof(NSVGpath) + 8 * 2 * sizeof(float));
    nsvg__cubicBezTo(parser, 3, 3, 4, 4, 5, 5);
    assert(SvgNativeAllocationLimitExceeded());
    assert(parser->allocationFailed);
    nsvg__addPath(parser, 0);
    assert(parser->plist == NULL);
    nsvg__resetPath(parser);
    nsvg__moveTo(parser, 0, 0);
    nsvg__lineTo(parser, 6, 6);
    nsvg__addPath(parser, 0);
    assert(parser->plist == NULL);
    nsvg__deleteParser(parser);

    SvgSetNativeAllocationLimit(0);
    parser = nsvg__createParser();
    assert(parser != NULL);
    nsvg__moveTo(parser, 0, 0);
    nsvg__lineTo(parser, 1, 1);
    nsvg__lineTo(parser, 2, 2);
    nsvg__cubicBezTo(parser, 3, 3, 4, 4, 5, 5);
    nsvg__addPath(parser, 0);
    assert(parser->plist != NULL && parser->plist->npts == 10);
    nsvg__deleteParser(parser);
    puts("PASS: budget exhaustion rejects partial curves; healthy parser recovers");
    return 0;
}
