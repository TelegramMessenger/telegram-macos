#include <stdint.h>
#include "DocumentTransport.h"
#include "DocumentException.h"

uint32_t *document_crash_set_marker(uint32_t *marker);
uint32_t *document_crash_set_lane_marker(int32_t lane, uint32_t *marker);
void document_crash_mark_active(void);
