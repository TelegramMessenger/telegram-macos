#include <stdbool.h>
#include <stddef.h>

typedef struct ImageDecodeWebPBudget ImageDecodeWebPBudget;

ImageDecodeWebPBudget *ImageDecodeWebPBudgetCreate(size_t limit);
void ImageDecodeWebPBudgetRelease(ImageDecodeWebPBudget *budget);
ImageDecodeWebPBudget *ImageDecodeWebPBudgetBegin(ImageDecodeWebPBudget *budget, size_t limit);
void ImageDecodeWebPBudgetEnd(ImageDecodeWebPBudget *previous);
size_t ImageDecodeWebPBudgetBytes(ImageDecodeWebPBudget *budget);
size_t ImageDecodeWebPBudgetPeak(ImageDecodeWebPBudget *budget);
size_t ImageDecodeWebPBudgetLimit(ImageDecodeWebPBudget *budget);
bool ImageDecodeWebPBudgetExceeded(ImageDecodeWebPBudget *budget);
bool ImageDecodeWebPBudgetInvalidFree(ImageDecodeWebPBudget *budget);
