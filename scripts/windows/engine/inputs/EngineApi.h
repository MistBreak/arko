#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define ARKO_ENGINE_API_VERSION 1

typedef void (*ArkoEngineReply)(void *context, const char *json);
typedef void (*ArkoEngineEventSink)(void *context, const char *topic, const char *json);

typedef struct ArkoEngineApi {
  uint32_t version;
  uint32_t size;
  void (*setEventSink)(ArkoEngineEventSink sink, void *context);
  void (*hostCall)(const char *verb, const char *argsJson, uint64_t windowHandle, ArkoEngineReply reply, void *context);
  void (*engineCall)(const char *name, const char *profileDir, const char *argsJson, ArkoEngineReply reply, void *context);
  const char *(*testGateRefusal)(void);
} ArkoEngineApi;

typedef int (*ArkoAppStartFunction)(const ArkoEngineApi *engine);
typedef int (*ArkoAppPreTranslateFunction)(const void *message);
typedef void (*ArkoAppStopFunction)(void);
typedef int (*ArkoAppRunFunction)(void);
typedef const wchar_t *(*ArkoAppStartFailureFunction)(void);

#ifdef __cplusplus
}
#endif
