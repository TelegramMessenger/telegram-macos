#include "WidgetRenderNative.h"
#include "WidgetPixelMatrix.h"

bool WRSurfaceApplyWidgetMatrix(IOSurfaceRef surface, const int16_t *coefficients, size_t coefficientCount) {
    if (coefficients == NULL || coefficientCount != 16) return false;
    if (IOSurfaceGetPlaneCount(surface) != 0 || IOSurfaceGetBytesPerElement(surface) != 4) return false;
    return WRApplyWidgetPixelMatrix(IOSurfaceGetBaseAddress(surface), IOSurfaceGetAllocSize(surface),
                              IOSurfaceGetWidth(surface), IOSurfaceGetHeight(surface), IOSurfaceGetBytesPerRow(surface),
                              coefficients, coefficientCount);
}
