#include <stdio.h>
#include <string.h>

#include "arko_core.h"

static int fail(const char *what) {
  fprintf(stderr, "arko_core smoke failed: %s\n", what);
  return 1;
}

static int same(const arko_buf *buf, const char *text) {
  return buf->len == strlen(text) && memcmp(buf->ptr, text, buf->len) == 0;
}

int main(void) {
  uint8_t entropy[ARKO_ENTROPY_BYTES] = {0};
  arko_sync_keys *keys = NULL;
  arko_buf chain = {0}, scope = {0}, sealed = {0}, opened = {0}, wrong = {0};
  const char *payload = "from C";
  int status = 0;
  if (arko_abi_version() != ARKO_ABI_VERSION) return fail("abi version");
  if (arko_sync_keys_new(entropy, sizeof entropy, &keys) != ARKO_STATUS_OK) return fail("keys");
  if (arko_sync_chain_tag(keys, &chain) != ARKO_STATUS_OK || !same(&chain, "gbcx4r55mk3rlaegbggknyx4ta")) status = fail("chain tag");
  if (arko_sync_scope_tag(keys, (const uint8_t *)"app", 3, &scope) != ARKO_STATUS_OK || !same(&scope, "nr4ncp5iyqzqgjn6ol4zksqtne")) status = fail("scope tag");
  if (arko_sync_seal(keys, (const uint8_t *)payload, strlen(payload), scope.ptr, scope.len, (const uint8_t *)"f1", 2, &sealed) != ARKO_STATUS_OK || sealed.len != 4 + 12 + 1024 + 16) status = fail("seal");
  if (arko_sync_open(keys, sealed.ptr, sealed.len, scope.ptr, scope.len, (const uint8_t *)"f1", 2, &opened) != ARKO_STATUS_OK || !same(&opened, payload)) status = fail("open");
  if (arko_sync_open(keys, sealed.ptr, sealed.len, scope.ptr, scope.len, (const uint8_t *)"f2", 2, &wrong) != ARKO_STATUS_AUTHENTICATION || !same(&wrong, "{\"code\":\"authentication\"}")) status = fail("wrong file id");
  arko_buf_free(&chain);
  arko_buf_free(&scope);
  arko_buf_free(&sealed);
  arko_buf_free(&opened);
  arko_buf_free(&wrong);
  if (chain.ptr != NULL || chain.len != 0) status = fail("free resets the buffer");
  arko_sync_keys_free(keys);
  if (status == 0) printf("arko_core smoke passed\n");
  return status;
}
