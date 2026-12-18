#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct VTStream VTStream;
// Access a stream from one serial executor. Never destroy one on the UI thread.
VTStream *vt_open(const char *magnet, const char *directory, int32_t index);
// Zero means still waiting for peers, a negative result is terminal.
int64_t vt_prepare(VTStream *stream);
const char *vt_extension(VTStream *stream);
int32_t vt_peers(VTStream *stream);
int32_t vt_read(VTStream *stream, int64_t offset, void *bytes, int32_t capacity);
void vt_close(VTStream *stream);
#ifdef __cplusplus
}
#endif
