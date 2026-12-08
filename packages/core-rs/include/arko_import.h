#pragma once

#include <stddef.h>
#include <stdint.h>

#define ARKO_IMPORT_ABI_VERSION 1

#define ARKO_IMPORT_MAX_INPUT_BYTES ((64 * 1024) * 1024)

typedef enum arko_import_status {
  ARKO_IMPORT_STATUS_OK = 0,
  ARKO_IMPORT_STATUS_INVALID_ARGUMENT = 1,
  ARKO_IMPORT_STATUS_TOO_LARGE = 2,
  ARKO_IMPORT_STATUS_NOT_FOUND = 3,
  ARKO_IMPORT_STATUS_UNREADABLE = 4,
} arko_import_status;

typedef struct arko_import_bytes {
  const uint8_t *ptr;
  size_t len;
} arko_import_bytes;

typedef struct arko_import_buf {
  uint8_t *ptr;
  size_t len;
} arko_import_buf;

#ifdef __cplusplus
extern "C" {
#endif

uint32_t arko_import_abi_version(void);

enum arko_import_status arko_import_chromium_bookmarks(const struct arko_import_bytes *bookmarks,
                                                         const struct arko_import_bytes *account_bookmarks,
                                                         struct arko_import_buf *out);

enum arko_import_status arko_import_netscape_bookmarks(const struct arko_import_bytes *html,
                                                         struct arko_import_buf *out);

void arko_import_buf_free(struct arko_import_buf *buf);

#ifdef __cplusplus
}
#endif
