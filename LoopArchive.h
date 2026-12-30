#ifndef LoopArchive_h
#define LoopArchive_h
#include <stdint.h>
typedef int32_t (*LoopProgress)(void *context, int64_t written, int64_t inputOffset);
int32_t loop_extract(const char *source, const char *destination, int64_t maxBytes, LoopProgress progress, void *context, char *error, int32_t errorCapacity);
#endif
