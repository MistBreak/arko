#pragma once

#include <stddef.h>
#include <stdint.h>

#define ARKO_ABI_VERSION 1

#define ARKO_ENTROPY_BYTES 32

#define ARKO_MAX_PAYLOAD_BYTES ((1024 * 1024) * 1024)

#define ARKO_MAX_SEALED_FILE_BYTES (ARKO_MAX_PAYLOAD_BYTES + 4096)

#define ARKO_MAX_LABEL_BYTES (64 * 1024)

#define ARKO_MAX_PASSWORD_FIELD_BYTES ARKO_MAX_PAYLOAD_BYTES

#define ARKO_MAX_SEALED_PASSWORD_BYTES (ARKO_MAX_PAYLOAD_BYTES + (ARKO_MAX_PAYLOAD_BYTES / 2))

#define ARKO_MAX_PHRASE_BYTES 4096

#define ARKO_MAX_LISTING_JSON_BYTES ((16 * 1024) * 1024)

typedef enum arko_status {
  ARKO_STATUS_OK = 0,
  ARKO_STATUS_INVALID_ARGUMENT = 1,
  ARKO_STATUS_TOO_LARGE = 2,
  ARKO_STATUS_FORMAT = 3,
  ARKO_STATUS_AUTHENTICATION = 4,
  ARKO_STATUS_PHRASE = 5,
  ARKO_STATUS_RANDOM = 6,
  ARKO_STATUS_OUTPUT_IN_USE = 7,
} arko_status;

typedef struct arko_sync_keys arko_sync_keys;

typedef struct arko_buf {
  uint8_t *ptr;
  size_t len;
} arko_buf;

#ifdef __cplusplus
extern "C" {
#endif

uint32_t arko_abi_version(void);

void arko_buf_free(struct arko_buf *buf);

enum arko_status arko_sync_keys_new(const uint8_t *entropy,
                                      size_t entropy_len,
                                      struct arko_sync_keys **out);

void arko_sync_keys_free(struct arko_sync_keys *keys);

enum arko_status arko_sync_chain_tag(const struct arko_sync_keys *keys, struct arko_buf *out);

enum arko_status arko_sync_scope_tag(const struct arko_sync_keys *keys,
                                       const uint8_t *scope,
                                       size_t scope_len,
                                       struct arko_buf *out);

enum arko_status arko_sync_seal(const struct arko_sync_keys *keys,
                                  const uint8_t *payload,
                                  size_t payload_len,
                                  const uint8_t *scope_tag,
                                  size_t scope_tag_len,
                                  const uint8_t *file_id,
                                  size_t file_id_len,
                                  struct arko_buf *out);

enum arko_status arko_sync_open(const struct arko_sync_keys *keys,
                                  const uint8_t *file,
                                  size_t file_len,
                                  const uint8_t *scope_tag,
                                  size_t scope_tag_len,
                                  const uint8_t *file_id,
                                  size_t file_id_len,
                                  struct arko_buf *out);

enum arko_status arko_sync_seal_password(const struct arko_sync_keys *keys,
                                           const uint8_t *password,
                                           size_t password_len,
                                           const uint8_t *origin,
                                           size_t origin_len,
                                           const uint8_t *username,
                                           size_t username_len,
                                           struct arko_buf *out);

enum arko_status arko_sync_open_password(const struct arko_sync_keys *keys,
                                           const uint8_t *sealed,
                                           size_t sealed_len,
                                           const uint8_t *origin,
                                           size_t origin_len,
                                           const uint8_t *username,
                                           size_t username_len,
                                           struct arko_buf *out);

enum arko_status arko_sync_new_file_id(struct arko_buf *out);

enum arko_status arko_phrase_generate_entropy(struct arko_buf *out);

enum arko_status arko_phrase_from_entropy(const uint8_t *entropy,
                                            size_t entropy_len,
                                            struct arko_buf *out);

enum arko_status arko_phrase_to_entropy(const uint8_t *text,
                                          size_t text_len,
                                          struct arko_buf *out);

enum arko_status arko_vault_list(const uint8_t *request,
                                   size_t request_len,
                                   struct arko_buf *out);

#ifdef __cplusplus
}
#endif
