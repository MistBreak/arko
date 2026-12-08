#pragma once

#include <stddef.h>
#include <stdint.h>

#define ARKO_UPDATE_ABI_VERSION 1

#define ARKO_UPDATE_MAX_MANIFEST_BYTES 4096

#define ARKO_UPDATE_SIGNATURE_BYTES 64

#define ARKO_UPDATE_PUBLIC_KEY_BYTES 32

#define ARKO_UPDATE_SHA256_BYTES 32

#define ARKO_UPDATE_MAX_VERSION_BYTES 64

#define ARKO_UPDATE_MAX_PACKAGE_BYTES 536870912

#define ARKO_UPDATE_KIND_DEB 0

#define ARKO_UPDATE_KIND_TARBALL 1

#define ARKO_UPDATE_KIND_APPIMAGE 2

#define ARKO_UPDATE_CHANNEL_STABLE 0

#define ARKO_UPDATE_CHANNEL_NIGHTLY 1

#define ARKO_UPDATE_WINDOWS_MAX_MANIFEST_BYTES 65536

#define ARKO_UPDATE_WINDOWS_MAX_INSTALLER_BYTES 1073741824

#define ARKO_UPDATE_WINDOWS_MAX_URL_BYTES 512

#define ARKO_UPDATE_WINDOWS_CPU_X64 0

#define ARKO_UPDATE_WINDOWS_CPU_ARM64 1

typedef enum arko_update_status {
  ARKO_UPDATE_STATUS_OK = 0,
  ARKO_UPDATE_STATUS_INVALID_ARGUMENT = 1,
  ARKO_UPDATE_STATUS_TOO_LARGE = 2,
  ARKO_UPDATE_STATUS_MANIFEST = 3,
  ARKO_UPDATE_STATUS_SIGNATURE = 4,
  ARKO_UPDATE_STATUS_NOT_NEWER = 5,
  ARKO_UPDATE_STATUS_KIND = 6,
  ARKO_UPDATE_STATUS_VERSION = 7,
  ARKO_UPDATE_STATUS_CHANNEL = 8,
} arko_update_status;

typedef struct arko_update_package {
  uint64_t size;
  uint8_t sha256[ARKO_UPDATE_SHA256_BYTES];
} arko_update_package;

typedef struct arko_update_windows_package {
  uint64_t build;
  uint64_t bytes;
  uint8_t sha256[ARKO_UPDATE_SHA256_BYTES];
  size_t version_len;
  uint8_t version[ARKO_UPDATE_MAX_VERSION_BYTES];
  size_t url_len;
  uint8_t url[ARKO_UPDATE_WINDOWS_MAX_URL_BYTES];
} arko_update_windows_package;

#ifdef __cplusplus
extern "C" {
#endif

uint32_t arko_update_abi_version(void);

enum arko_update_status arko_update_verify_linux(const uint8_t *manifest,
                                                   size_t manifest_len,
                                                   const uint8_t *signature,
                                                   size_t signature_len,
                                                   const uint8_t *public_key,
                                                   size_t public_key_len,
                                                   const uint8_t *version,
                                                   size_t version_len,
                                                   const uint8_t *installed,
                                                   size_t installed_len,
                                                   uint32_t kind,
                                                   struct arko_update_package *out);

enum arko_update_status arko_update_verify_windows(const uint8_t *manifest,
                                                     size_t manifest_len,
                                                     const uint8_t *signature,
                                                     size_t signature_len,
                                                     const uint8_t *public_key,
                                                     size_t public_key_len,
                                                     const uint8_t *published_under,
                                                     size_t published_under_len,
                                                     uint32_t cpu,
                                                     uint64_t current_build,
                                                     struct arko_update_windows_package *out);

enum arko_update_status arko_update_compare_versions(const uint8_t *left,
                                                       size_t left_len,
                                                       const uint8_t *right,
                                                       size_t right_len,
                                                       int32_t *out);

enum arko_update_status arko_update_channel_of(const uint8_t *version,
                                                 size_t version_len,
                                                 uint32_t *out);

enum arko_update_status arko_update_check_offer(const uint8_t *candidate,
                                                  size_t candidate_len,
                                                  const uint8_t *installed,
                                                  size_t installed_len,
                                                  uint32_t channel);

#ifdef __cplusplus
}
#endif
