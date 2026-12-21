#ifndef ARKO_ENGINE_API_H_
#define ARKO_ENGINE_API_H_

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(_WIN32) && (defined(_M_IX86) || defined(_M_X64) || defined(__i386__) || defined(__x86_64__))
#define ARKO_CALL __cdecl
#else
#define ARKO_CALL
#endif

#if defined(__cplusplus)
#define ARKO_STATIC_ASSERT(condition, message) static_assert(condition, message)
#else
#define ARKO_STATIC_ASSERT(condition, message) _Static_assert(condition, message)
#endif

#define ARKO_ENGINE_API_VERSION 2
#define ARKO_ENGINE_API_MIN_VERSION 1
#define ARKO_ENGINE_API_V1_SIZE 40
#define ARKO_APP_ABI_VERSION 2

#define ARKO_ENGINE_OK 0
#define ARKO_ENGINE_ERROR_UNSUPPORTED 1
#define ARKO_ENGINE_ERROR_BAD_ARGUMENT 2
#define ARKO_ENGINE_ERROR_WRONG_THREAD 3
#define ARKO_ENGINE_ERROR_STOPPING 4

#define ARKO_ENGINE_FD_READABLE 0x1u
#define ARKO_ENGINE_FD_WRITABLE 0x2u

#define ARKO_ENGINE_SURFACE_NONE 0u
#define ARKO_ENGINE_SURFACE_WIN32 1u
#define ARKO_ENGINE_SURFACE_X11 2u
#define ARKO_ENGINE_SURFACE_WAYLAND 3u

#define ARKO_ENGINE_WINDOW_SURFACE_V1_SIZE 32u

#define ARKO_APP_START_OK 0

#define ARKO_APP_ABI_VERSION_SYMBOL "ArkoAppAbiVersion"
#define ARKO_APP_START_SYMBOL "ArkoAppStart"
#define ARKO_APP_PRE_TRANSLATE_MESSAGE_SYMBOL "ArkoAppPreTranslateMessage"
#define ARKO_APP_STOP_SYMBOL "ArkoAppStop"
#define ARKO_APP_START_FAILURE_SYMBOL "ArkoAppStartFailure"
#define ARKO_APP_START_FAILURE_TEXT_SYMBOL "ArkoAppStartFailureText"

#if defined(_WIN32)
#define ARKO_APP_LIBRARY_NAME "ArkoApp.dll"
#else
#define ARKO_APP_LIBRARY_NAME "libarko_app.so"
#endif

typedef void (ARKO_CALL *ArkoEngineReply)(void *context, const char *json);
typedef void (ARKO_CALL *ArkoEngineEventSink)(void *context, const char *topic, const char *json);
typedef void (ARKO_CALL *ArkoEngineTask)(void *context);
typedef void (ARKO_CALL *ArkoEngineFdReady)(void *context, int32_t fd, uint32_t ready);
typedef void (ARKO_CALL *ArkoEngineAsk)(void *context, const char *questionJson, ArkoEngineReply answer, void *answerContext);

typedef struct ArkoEngineDisplay {
  uint32_t size;
  uint32_t kind;
  const char *name;
  void *nativeDisplay;
} ArkoEngineDisplay;

typedef struct ArkoEngineWindowSurface {
  uint32_t size;
  uint32_t kind;
  uint64_t windowHandle;
  void *nativeDisplay;
  void *nativeSurface;
  void *nativeShellSurface;
  void *nativeToplevel;
} ArkoEngineWindowSurface;

typedef struct ArkoEngineApi {
  uint32_t version;
  uint32_t size;
  void (ARKO_CALL *setEventSink)(ArkoEngineEventSink sink, void *context);
  void (ARKO_CALL *hostCall)(const char *verb, const char *argsJson, uint64_t windowHandle, ArkoEngineReply reply, void *context);
  void (ARKO_CALL *engineCall)(const char *name, const char *profileDir, const char *argsJson, ArkoEngineReply reply, void *context);
  const char *(ARKO_CALL *testGateRefusal)(void);
  int32_t (ARKO_CALL *postTask)(uint64_t delayMicroseconds, ArkoEngineTask task, void *context);
  uint64_t (ARKO_CALL *watchFd)(int32_t fd, uint32_t interest, ArkoEngineFdReady ready, void *context);
  void (ARKO_CALL *unwatchFd)(uint64_t watch);
  const ArkoEngineDisplay *(ARKO_CALL *display)(void);
  int32_t (ARKO_CALL *attachWindow)(const ArkoEngineWindowSurface *surface);
  void (ARKO_CALL *detachWindow)(uint64_t windowHandle);
  void (ARKO_CALL *setQuestionHandler)(ArkoEngineAsk ask, void *context);
  void (ARKO_CALL *setDisplayDispatch)(ArkoEngineTask dispatch, void *context);
} ArkoEngineApi;

typedef uint32_t (ARKO_CALL *ArkoAppAbiVersionFunction)(void);
typedef int32_t (ARKO_CALL *ArkoAppStartFunction)(const ArkoEngineApi *engine);
typedef int32_t (ARKO_CALL *ArkoAppPreTranslateFunction)(const void *message);
typedef void (ARKO_CALL *ArkoAppStopFunction)(void);
typedef const char *(ARKO_CALL *ArkoAppStartFailureTextFunction)(void);
typedef int (ARKO_CALL *ArkoAppRunFunction)(void);
typedef const wchar_t *(ARKO_CALL *ArkoAppStartFailureFunction)(void);

ARKO_STATIC_ASSERT(offsetof(ArkoEngineApi, setEventSink) == 8, "the table starts with two 32-bit words");
ARKO_STATIC_ASSERT(sizeof(uint64_t) == 8, "64-bit handles are 8 bytes");

#if UINTPTR_MAX == 0xFFFFFFFFFFFFFFFFu
ARKO_STATIC_ASSERT(offsetof(ArkoEngineApi, postTask) == ARKO_ENGINE_API_V1_SIZE, "the v1 table is 40 bytes");
ARKO_STATIC_ASSERT(offsetof(ArkoEngineApi, setDisplayDispatch) == 96, "setDisplayDispatch is the last v2 field");
ARKO_STATIC_ASSERT(sizeof(ArkoEngineApi) == 104, "the v2 table is 104 bytes");
ARKO_STATIC_ASSERT(sizeof(ArkoEngineDisplay) == 24, "ArkoEngineDisplay is 24 bytes");
ARKO_STATIC_ASSERT(offsetof(ArkoEngineDisplay, nativeDisplay) == 16, "nativeDisplay follows name");
ARKO_STATIC_ASSERT(sizeof(ArkoEngineWindowSurface) == 48, "ArkoEngineWindowSurface is 48 bytes");
ARKO_STATIC_ASSERT(offsetof(ArkoEngineWindowSurface, windowHandle) == 8, "windowHandle follows kind");
ARKO_STATIC_ASSERT(offsetof(ArkoEngineWindowSurface, nativeSurface) == 24, "nativeSurface follows nativeDisplay");
ARKO_STATIC_ASSERT(offsetof(ArkoEngineWindowSurface, nativeShellSurface) == ARKO_ENGINE_WINDOW_SURFACE_V1_SIZE, "the shell surface follows the v1 fields");
ARKO_STATIC_ASSERT(offsetof(ArkoEngineWindowSurface, nativeToplevel) == 40, "nativeToplevel is the last field");
#endif

#ifdef __cplusplus
}
#endif

#endif
