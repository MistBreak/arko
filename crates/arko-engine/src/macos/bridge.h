#ifndef ARKO_ENGINE_BRIDGE_H
#define ARKO_ENGINE_BRIDGE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef int32_t ArkoBridgeStatus;

enum {
  ARKO_BRIDGE_OK = 0,
  ARKO_BRIDGE_NOT_LOADED = 1,
  ARKO_BRIDGE_NOT_STARTED = 2,
  ARKO_BRIDGE_WRONG_THREAD = 3,
  ARKO_BRIDGE_UNKNOWN_WINDOW = 4,
  ARKO_BRIDGE_UNKNOWN_TAB = 5,
  ARKO_BRIDGE_UNKNOWN_PROFILE = 6,
  ARKO_BRIDGE_UNSUPPORTED = 7,
  ARKO_BRIDGE_BAD_ARGUMENT = 8,
  ARKO_BRIDGE_FAILED = 9,
  ARKO_BRIDGE_ALREADY_RUNNING = 10,
  ARKO_BRIDGE_NO_HOST = 11,
};

enum {
  ARKO_COMPLETION_OK = 0,
  ARKO_COMPLETION_ERROR = 1,
  ARKO_COMPLETION_CANCELLED = 2,
};

#define ARKO_BRIDGE_CREATE_WINDOW UINT64_MAX

typedef struct ArkoBridgeHost {
  uint32_t size;
  void *context;
  void (*event)(void *context, const char *json);
  int32_t (*decide)(void *context, const char *json);
  uint64_t (*new_window)(void *context, uint64_t profile, const char *kind, bool placed);
  char *(*answer)(void *context, const char *json);
  void (*release_answer)(void *context, char *answer);
  void (*complete)(void *context, uint64_t request, int32_t status, const char *json, const uint8_t *bytes, size_t length);
} ArkoBridgeHost;

ArkoBridgeStatus arko_bridge_install(const ArkoBridgeHost *host);
bool arko_bridge_is_main_thread(void);
char *arko_bridge_check_classes(const char *image);
bool arko_bridge_engine_started(void);
bool arko_bridge_reports_profile_acquisition(void);
void arko_bridge_set_profile_acquired(int32_t (*acquired)(const char *user_data_dir));
void arko_bridge_set_will_shut_down(void (*will_shut_down)(bool session_ending));
void arko_bridge_set_shutdown_will_begin(void (*shutdown_will_begin)(bool session_ending));
ArkoBridgeStatus arko_bridge_release_confirms(bool close_anyway, uint64_t *released);

void arko_bridge_set_occlusion_preview_delay(uint32_t seconds);
ArkoBridgeStatus arko_bridge_run(int32_t argc, const char *const *argv, int32_t *exit_code);
ArkoBridgeStatus arko_bridge_engine_call(const char *json, char **out_json);
ArkoBridgeStatus arko_bridge_engine_async(const char *json, uint64_t request);

ArkoBridgeStatus arko_bridge_profile_call(uint64_t profile, const char *json, char **out_json);
ArkoBridgeStatus arko_bridge_profile_async(uint64_t profile, const char *json, uint64_t request);

ArkoBridgeStatus arko_bridge_window_create(double x, double y, double width, double height, uint64_t *out_window);
ArkoBridgeStatus arko_bridge_window_call(uint64_t window, const char *json, char **out_json);
ArkoBridgeStatus arko_bridge_window_object(uint64_t window, uint32_t which, void **out_object);

ArkoBridgeStatus arko_bridge_tab_call(uint64_t tab, const char *json, char **out_json);
ArkoBridgeStatus arko_bridge_tab_async(uint64_t tab, const char *json, uint64_t request);
ArkoBridgeStatus arko_bridge_capture_copy(uint64_t frame, const char *json, uint64_t request);
ArkoBridgeStatus arko_bridge_capture_copy_image(const uint8_t *bytes, size_t length, double points_width, double points_height, uint64_t job, uint64_t request);
ArkoBridgeStatus arko_bridge_capture_begin_copy(uint64_t tab, uint64_t job);
ArkoBridgeStatus arko_bridge_capture_cancel_copy(uint64_t job);
ArkoBridgeStatus arko_bridge_capture_copy_is_live(uint64_t job);
ArkoBridgeStatus arko_bridge_capture_release(uint64_t frame);
ArkoBridgeStatus arko_bridge_tab_view(uint64_t tab, uint32_t which, void **out_view);
ArkoBridgeStatus arko_bridge_tab_password(uint64_t tab, const char *action, const char *username, const uint8_t *password, size_t length);
ArkoBridgeStatus arko_bridge_tab_object_sleep_if_unused(void *tab, double seconds, char **out_json);
bool arko_bridge_tab_object_wake_if_sleeping(void *tab);
ArkoBridgeStatus arko_bridge_tab_at(void *window, double x, double y, uint64_t *out_tab);
ArkoBridgeStatus arko_bridge_tab_object_at(void *window, double x, double y, void *const *tabs, size_t count, int64_t *out_index);

ArkoBridgeStatus arko_bridge_page_view(void *view, uint32_t query, bool *out_answer);
ArkoBridgeStatus arko_bridge_set_scroll_observer(bool enabled);

void arko_bridge_retain(void *object);
void arko_bridge_release(void *object);
void arko_bridge_free(char *text);

ArkoBridgeStatus arko_bridge_install_background_guard(void);
bool arko_bridge_background_guard_installed(void);
void arko_bridge_set_consent_epoch(const char *epoch);
ArkoBridgeStatus arko_bridge_window_levels(void *window, int64_t *asked, int64_t *actual);
ArkoBridgeStatus arko_bridge_menu_install(const char *json);
ArkoBridgeStatus arko_bridge_menu_set_enabled(const char *json);
ArkoBridgeStatus arko_bridge_menu_build_describe(const char *json, char **out_json);
ArkoBridgeStatus arko_bridge_dock_menu_install(const char *json);
ArkoBridgeStatus arko_bridge_alert(const char *json, void *window, uint64_t request);
ArkoBridgeStatus arko_bridge_alert_take_away(uint64_t request);
ArkoBridgeStatus arko_bridge_alert_describe(const char *json, char **out_json);
ArkoBridgeStatus arko_bridge_alert_dismiss(const char *tag);
ArkoBridgeStatus arko_bridge_file_panel(const char *json, void *window, uint64_t request);
ArkoBridgeStatus arko_bridge_share(const char *json, void *view, double x, double y, double width, double height);
ArkoBridgeStatus arko_bridge_workspace(const char *json, char **out_json);
ArkoBridgeStatus arko_bridge_workspace_open(const char *json, uint64_t request);
ArkoBridgeStatus arko_bridge_install_app_events(bool urls, bool reopen);
ArkoBridgeStatus arko_bridge_ask_before_terminating(void);
ArkoBridgeStatus arko_bridge_set_terminate_check_seconds(double seconds);
ArkoBridgeStatus arko_bridge_answer_terminate(bool quit, uint64_t asked);
ArkoBridgeStatus arko_bridge_set_handoff(void *window, const char *url, const char *title);

typedef void (*ArkoHostedVoidSuper)(void *thunk);
typedef bool (*ArkoHostedBoolSuper)(void *thunk);

typedef struct ArkoHostedWindowHooks {
  uint32_t size;
  void *context;
  void (*send_event)(void *context, void *window, void *event, ArkoHostedVoidSuper call_super, void *thunk);
  void (*key_down)(void *context, void *window, void *event, ArkoHostedVoidSuper call_super, void *thunk);
  bool (*make_first_responder)(void *context, void *window, void *responder, ArkoHostedBoolSuper call_super, void *thunk);
  bool (*perform_key_equivalent)(void *context, void *window, void *event, ArkoHostedBoolSuper call_super, void *thunk);
} ArkoHostedWindowHooks;

ArkoBridgeStatus arko_bridge_style_browser_window(void *window);
void arko_bridge_prepare_little_link_window(void *window);
void arko_bridge_bring_little_window_here(void *window);
void arko_bridge_show_in_front_with_keyboard(void *window);
void arko_bridge_give_keyboard(void *window);
bool arko_bridge_close_foreign_window(void *window);
ArkoBridgeStatus arko_bridge_hosted_hooks_install(const ArkoHostedWindowHooks *hooks);
ArkoBridgeStatus arko_bridge_hosted_hooks_remove(uint64_t *restored);
bool arko_bridge_hosted_hooks_installed(void);
ArkoBridgeStatus arko_bridge_hosted_window_attach(void *window);
ArkoBridgeStatus arko_bridge_hosted_window_attach_engine(uint64_t window);
ArkoBridgeStatus arko_bridge_hosted_window_detach(void *window);
bool arko_bridge_hosted_window_attached(void *window);
uint64_t arko_bridge_hosted_window_count(void);

#ifdef __cplusplus
}
#endif

#endif
