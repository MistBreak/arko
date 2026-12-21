#include "arko/win/api.h"

#include <windows.h>

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <thread>
#include <unordered_map>
#include <utility>

#include "arko/desktop/ac_desktop_engine_api.h"
#include "arko/win/ac_calls.h"
#include "arko/win/host.h"
#include "arko/win/main.h"
#include "arko/win/profiles.h"
#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/json/json_reader.h"
#include "base/location.h"
#include "base/memory/scoped_refptr.h"
#include "base/no_destructor.h"
#include "base/task/single_thread_task_runner.h"
#include "base/time/time.h"
#include "chrome/browser/arko/ac_sensitive_args.h"
#include "chrome/browser/profiles/profile.h"

extern "C" void ac_engine_set_event_sink(ac_engine_event_t sink, void* context);

namespace arko_win {

namespace {

enum class ApiPhase {
  kIdle,
  kStarting,
  kRunning,
  kStopping,
  kStopped,
};

struct ApiState {
  std::mutex mutex;
  ApiPhase phase = ApiPhase::kIdle;
  std::thread::id ui_thread;
  scoped_refptr<base::SingleThreadTaskRunner> ui_runner;
  int inline_call_depth = 0;
};

ApiState& State() {
  static base::NoDestructor<ApiState> state;
  return *state;
}

bool OnUiThread() {
  ApiState& state = State();
  std::lock_guard<std::mutex> lock(state.mutex);
  return state.ui_thread != std::thread::id() &&
         std::this_thread::get_id() == state.ui_thread;
}

bool CanDeliverCallback() {
  ApiState& state = State();
  std::lock_guard<std::mutex> lock(state.mutex);
  return state.phase == ApiPhase::kStarting ||
         state.phase == ApiPhase::kRunning;
}

bool CanDeliverReply(bool is_inline) {
  ApiState& state = State();
  std::lock_guard<std::mutex> lock(state.mutex);
  if (state.phase == ApiPhase::kStarting ||
      state.phase == ApiPhase::kRunning) {
    return true;
  }
  return state.phase == ApiPhase::kStopping && is_inline &&
         state.inline_call_depth > 0;
}

class ScopedInlineCall {
 public:
  ScopedInlineCall() {
    ApiState& state = State();
    std::lock_guard<std::mutex> lock(state.mutex);
    ++state.inline_call_depth;
  }

  ~ScopedInlineCall() {
    ApiState& state = State();
    std::lock_guard<std::mutex> lock(state.mutex);
    if (state.inline_call_depth > 0) {
      --state.inline_call_depth;
    }
  }

  ScopedInlineCall(const ScopedInlineCall&) = delete;
  ScopedInlineCall& operator=(const ScopedInlineCall&) = delete;
};

bool TryAdmitUiTask(base::TimeDelta delay, base::OnceClosure closure) {
  ApiState& state = State();
  std::lock_guard<std::mutex> lock(state.mutex);
  if (state.phase != ApiPhase::kStarting &&
      state.phase != ApiPhase::kRunning) {
    return false;
  }
  if (!state.ui_runner) {
    return false;
  }
  return delay.is_zero()
             ? state.ui_runner->PostTask(FROM_HERE, std::move(closure))
             : state.ui_runner->PostDelayedTask(FROM_HERE, std::move(closure),
                                                delay);
}

ArkoEngineEventSink g_sink = nullptr;
void* g_sink_context = nullptr;
ArkoEngineAsk g_question_handler = nullptr;
void* g_question_handler_context = nullptr;

struct AnswerSlot {
  bool answered = false;
  std::string json;
};

struct QuestionRegistry {
  std::mutex mutex;
  uintptr_t next_token = 1;
  std::unordered_map<uintptr_t, AnswerSlot*> open;
};

QuestionRegistry& Questions() {
  static base::NoDestructor<QuestionRegistry> registry;
  return *registry;
}

void ARKO_CALL OnQuestionAnswer(void* context, const char* json) {
  const uintptr_t token = reinterpret_cast<uintptr_t>(context);
  if (token == 0 || !json) {
    return;
  }
  QuestionRegistry& registry = Questions();
  std::lock_guard<std::mutex> lock(registry.mutex);
  auto found = registry.open.find(token);
  if (found == registry.open.end() || !found->second ||
      found->second->answered) {
    return;
  }
  found->second->answered = true;
  found->second->json = json;
}

class AppReply {
 public:
  AppReply(ArkoEngineReply callback,
           void* context,
           std::shared_ptr<bool> inline_flag)
      : callback_(callback),
        context_(reinterpret_cast<uintptr_t>(context)),
        inline_flag_(std::move(inline_flag)) {}

  AppReply(AppReply&& other) noexcept
      : callback_(std::exchange(other.callback_, nullptr)),
        context_(std::exchange(other.context_, 0)),
        inline_flag_(std::move(other.inline_flag_)) {}

  AppReply& operator=(AppReply&& other) noexcept {
    if (this != &other) {
      DeliverErrorIfPending();
      callback_ = std::exchange(other.callback_, nullptr);
      context_ = std::exchange(other.context_, 0);
      inline_flag_ = std::move(other.inline_flag_);
    }
    return *this;
  }

  ~AppReply() { DeliverErrorIfPending(); }

  void SendJson(std::string json) {
    if (!callback_) {
      return;
    }
    ArkoEngineReply callback = std::exchange(callback_, nullptr);
    uintptr_t context = std::exchange(context_, 0);
    if (!OnUiThread()) {
      inline_flag_.reset();
      TryAdmitUiTask(
          base::TimeDelta(),
          base::BindOnce(
              [](ArkoEngineReply cb, uintptr_t ctx, std::string payload) {
                if (CanDeliverReply(false)) {
                  cb(reinterpret_cast<void*>(ctx), payload.c_str());
                }
              },
              callback, context, std::move(json)));
      return;
    }
    const bool is_inline = inline_flag_ && *inline_flag_;
    inline_flag_.reset();
    if (!CanDeliverReply(is_inline)) {
      return;
    }
    callback(reinterpret_cast<void*>(context), json.c_str());
  }

  void SendSecretJson(arko::Secret payload) {
    if (!callback_) {
      return;
    }
    ArkoEngineReply callback = std::exchange(callback_, nullptr);
    uintptr_t context = std::exchange(context_, 0);
    if (!OnUiThread()) {
      inline_flag_.reset();
      TryAdmitUiTask(
          base::TimeDelta(),
          base::BindOnce(
              [](ArkoEngineReply cb, uintptr_t ctx, arko::Secret secret) {
                if (CanDeliverReply(false)) {
                  cb(reinterpret_cast<void*>(ctx), secret.value().c_str());
                }
              },
              callback, context, std::move(payload)));
      return;
    }
    const bool is_inline = inline_flag_ && *inline_flag_;
    inline_flag_.reset();
    if (!CanDeliverReply(is_inline)) {
      return;
    }
    callback(reinterpret_cast<void*>(context), payload.value().c_str());
  }

  void SendValue(base::ValueView value) {
    SendJson(arko::desktop::SerializeJson(value));
  }

  void SendDict(base::DictValue dict) {
    SendJson(arko::desktop::SerializeJson(dict));
  }

 private:
  void DeliverErrorIfPending() {
    if (callback_) {
      SendDict(Error("no reply"));
    }
  }

  ArkoEngineReply callback_ = nullptr;
  uintptr_t context_ = 0;
  std::shared_ptr<bool> inline_flag_;
};

void DeliverWrongThread(ArkoEngineReply reply, void* context) {
  if (!reply) {
    return;
  }
  TryAdmitUiTask(
      base::TimeDelta(),
      base::BindOnce(
          [](ArkoEngineReply cb, uintptr_t ctx) {
            if (CanDeliverReply(false)) {
              cb(reinterpret_cast<void*>(ctx), "{\"error\":\"wrong thread\"}");
            }
          },
          reply, reinterpret_cast<uintptr_t>(context)));
}

void DeliverValue(std::unique_ptr<AppReply> reply, base::Value result) {
  if (reply) {
    reply->SendValue(result);
  }
}

void ServiceReplyTrampoline(void* context, const char* json) {
  std::unique_ptr<AppReply> reply(static_cast<AppReply*>(context));
  if (reply) {
    reply->SendSecretJson(arko::Secret(std::string(json ? json : "{}")));
  }
}

void ARKO_CALL SetEventSink(ArkoEngineEventSink sink, void* context) {
  if (!OnUiThread()) {
    return;
  }
  g_sink = sink;
  g_sink_context = context;
}

void ARKO_CALL HostCall(const char* verb,
                         const char* args_json,
                         uint64_t window_handle,
                         ArkoEngineReply reply,
                         void* context) {
  if (!OnUiThread()) {
    DeliverWrongThread(reply, context);
    return;
  }
  auto inline_flag = std::make_shared<bool>(true);
  ScopedInlineCall inline_scope;
  auto app_reply = std::make_unique<AppReply>(reply, context, inline_flag);
  std::optional<base::DictValue> args = base::JSONReader::ReadDict(
      args_json && *args_json ? args_json : "{}", base::JSON_PARSE_RFC);
  if (!args) {
    app_reply->SendDict(Error("bad arguments"));
    *inline_flag = false;
    return;
  }
  ValueReply done = base::BindOnce(&DeliverValue, std::move(app_reply));
  Host::Get()->Call(verb ? verb : "", std::move(*args),
                    reinterpret_cast<HWND>(static_cast<uintptr_t>(window_handle)),
                    std::move(done));
  *inline_flag = false;
}

std::optional<std::string> CanonicalProfileNameFromPath(
    const base::FilePath& as_path) {
  if (!as_path.IsAbsolute()) {
    return std::nullopt;
  }
  const std::string base_name = as_path.BaseName().AsUTF8Unsafe();
  if (base_name == "Default") {
    return NameOfProfilePath(as_path);
  }
  if (!base_name.starts_with("Arko ")) {
    return std::nullopt;
  }
  const std::string decoded = NameOfProfilePath(as_path);
  if (decoded.empty()) {
    return std::nullopt;
  }
  const ProfileName canonical = ParseProfileName(decoded);
  if (canonical.off_the_record || canonical.directory != base_name) {
    return std::nullopt;
  }
  return decoded;
}

std::optional<std::string> ResolveEngineCallProfile(
    std::string_view profile_name) {
  if (profile_name.find('\\') == std::string_view::npos &&
      profile_name.find('/') == std::string_view::npos) {
    return std::string(profile_name);
  }
  const base::FilePath as_path = base::FilePath::FromUTF8Unsafe(profile_name);
  if (!as_path.IsAbsolute()) {
    return std::string(profile_name);
  }
  return CanonicalProfileNameFromPath(as_path);
}

void ARKO_CALL EngineCall(const char* name,
                           const char* profile_name,
                           const char* args_json,
                           ArkoEngineReply reply,
                           void* context) {
  if (!OnUiThread()) {
    DeliverWrongThread(reply, context);
    return;
  }
  auto inline_flag = std::make_shared<bool>(true);
  ScopedInlineCall inline_scope;
  auto app_reply = std::make_unique<AppReply>(reply, context, inline_flag);
  const std::string service = name ? name : "";
  ac_engine_call_t call = FindEngineCall(service);
  if (!call) {
    app_reply->SendDict(Error("unknown call"));
    *inline_flag = false;
    return;
  }
  std::optional<std::string> resolved =
      ResolveEngineCallProfile(profile_name ? profile_name : "");
  if (!resolved) {
    app_reply->SendDict(Error("unknown profile"));
    *inline_flag = false;
    return;
  }
  std::string profile = std::move(*resolved);
  WithProfile(
      profile,
      base::BindOnce(
          [](ac_engine_call_t call, std::string service,
             bool off_the_record, arko::Secret args,
             std::unique_ptr<AppReply> app_reply, Profile* profile) {
            auto pending = std::make_shared<std::unique_ptr<AppReply>>(
                std::move(app_reply));
            arko::desktop::RunEngineServiceCall(
                service, off_the_record, std::move(args), profile,
                base::BindOnce(
                    [](ac_engine_call_t call,
                       std::shared_ptr<std::unique_ptr<AppReply>> pending,
                       std::string_view,
                       const std::string& directory,
                       const std::string& arguments) {
                      std::unique_ptr<AppReply> reply = std::move(*pending);
                      call(directory.c_str(), arguments.c_str(),
                           &ServiceReplyTrampoline, reply.release());
                    },
                    call, pending),
                base::BindOnce(
                    [](std::shared_ptr<std::unique_ptr<AppReply>> pending,
                       std::string_view message) {
                      if (*pending) {
                        (*pending)->SendDict(Error(message));
                        pending->reset();
                      }
                    },
                    pending));
          },
          call, service, ParseProfileName(profile).off_the_record,
          arko::Secret(std::string(args_json && *args_json ? args_json : "{}")),
          std::move(app_reply)));
  *inline_flag = false;
}

const char* ARKO_CALL ApiTestGateRefusal() {
  return TestGateDecision();
}

int32_t ARKO_CALL PostTask(uint64_t delay_microseconds,
                            ArkoEngineTask task,
                            void* context) {
  if (!task) {
    return ARKO_ENGINE_ERROR_BAD_ARGUMENT;
  }
  constexpr uint64_t kMaxDelayMicros =
      static_cast<uint64_t>(std::numeric_limits<int64_t>::max() / 2);
  const base::TimeDelta delay = base::Microseconds(
      static_cast<int64_t>(std::min(delay_microseconds, kMaxDelayMicros)));
  const uintptr_t raw_ctx = reinterpret_cast<uintptr_t>(context);
  base::OnceClosure closure = base::BindOnce(
      [](ArkoEngineTask fn, uintptr_t ctx) {
        if (CanDeliverCallback()) {
          fn(reinterpret_cast<void*>(ctx));
        }
      },
      task, raw_ctx);
  return TryAdmitUiTask(delay, std::move(closure))
             ? ARKO_ENGINE_OK
             : ARKO_ENGINE_ERROR_STOPPING;
}

int32_t ARKO_CALL AttachWindow(const ArkoEngineWindowSurface* surface) {
  if (!OnUiThread()) {
    return ARKO_ENGINE_ERROR_WRONG_THREAD;
  }
  if (!CanDeliverCallback()) {
    return ARKO_ENGINE_ERROR_STOPPING;
  }
  constexpr uint32_t kMinSurfaceSize =
      static_cast<uint32_t>(offsetof(ArkoEngineWindowSurface, nativeDisplay));
  if (!surface || surface->size < kMinSurfaceSize ||
      surface->windowHandle == 0 ||
      surface->kind == ARKO_ENGINE_SURFACE_NONE) {
    return ARKO_ENGINE_ERROR_BAD_ARGUMENT;
  }
  if (surface->kind != ARKO_ENGINE_SURFACE_WIN32) {
    return ARKO_ENGINE_ERROR_UNSUPPORTED;
  }
  HWND hwnd =
      reinterpret_cast<HWND>(static_cast<uintptr_t>(surface->windowHandle));
  if (!hwnd || !::IsWindow(hwnd)) {
    return ARKO_ENGINE_ERROR_BAD_ARGUMENT;
  }
  Host::Get()->AttachWindow(hwnd);
  return ARKO_ENGINE_OK;
}

void ARKO_CALL DetachWindow(uint64_t window_handle) {
  if (!OnUiThread() || window_handle == 0) {
    return;
  }
  Host::Get()->DetachWindow(
      reinterpret_cast<HWND>(static_cast<uintptr_t>(window_handle)));
}

void ARKO_CALL SetQuestionHandler(ArkoEngineAsk ask, void* context) {
  if (!OnUiThread()) {
    return;
  }
  g_question_handler = ask;
  g_question_handler_context = context;
}

void ARKO_CALL SetDisplayDispatch(ArkoEngineTask, void*) {}

void OnEngineEvent(void* context, const char* topic, const char* json) {
  std::optional<base::DictValue> payload =
      base::JSONReader::ReadDict(json ? json : "{}", base::JSON_PARSE_RFC);
  if (!payload) {
    return;
  }
  if (const std::string* directory = payload->FindString("profile")) {
    payload->Set("profile", NameOfProfilePath(
                                base::FilePath::FromUTF8Unsafe(*directory)));
  }
  base::DictValue event;
  event.Set("topic", topic ? topic : "");
  event.Set("payload", std::move(*payload));
  Emit("engine", std::move(event));
}

const ArkoEngineApi kApiV1 = {
    1u,
    ARKO_ENGINE_API_V1_SIZE,
    &SetEventSink,
    &HostCall,
    &EngineCall,
    &ApiTestGateRefusal,
    nullptr,
    nullptr,
    nullptr,
    nullptr,
    nullptr,
    nullptr,
    nullptr,
    nullptr,
};

const ArkoEngineApi kApiV2 = {
    ARKO_ENGINE_API_VERSION,
    static_cast<uint32_t>(sizeof(ArkoEngineApi)),
    &SetEventSink,
    &HostCall,
    &EngineCall,
    &ApiTestGateRefusal,
    &PostTask,
    nullptr,
    nullptr,
    nullptr,
    &AttachWindow,
    &DetachWindow,
    &SetQuestionHandler,
    &SetDisplayDispatch,
};

}

const ArkoEngineApi* EngineApi() {
  return &kApiV2;
}

const ArkoEngineApi* EngineApiV1() {
  return &kApiV1;
}

void BeginApiStart() {
  ApiState& state = State();
  std::lock_guard<std::mutex> lock(state.mutex);
  state.ui_thread = std::this_thread::get_id();
  state.ui_runner = base::SingleThreadTaskRunner::GetCurrentDefault();
  state.phase = ApiPhase::kStarting;
}

void FinishApiStart(bool started) {
  {
    ApiState& state = State();
    std::lock_guard<std::mutex> lock(state.mutex);
    if (state.phase == ApiPhase::kStarting) {
      state.phase = started ? ApiPhase::kRunning : ApiPhase::kStopped;
    }
    if (!started) {
      state.ui_runner.reset();
    }
  }
  if (!started) {
    g_sink = nullptr;
    g_sink_context = nullptr;
    g_question_handler = nullptr;
    g_question_handler_context = nullptr;
  }
}

void BeginApiStop() {
  ApiState& state = State();
  std::lock_guard<std::mutex> lock(state.mutex);
  if (state.phase == ApiPhase::kStarting || state.phase == ApiPhase::kRunning) {
    state.phase = ApiPhase::kStopping;
  } else {
    state.phase = ApiPhase::kStopped;
  }
}

void FinishApiStop() {
  {
    ApiState& state = State();
    std::lock_guard<std::mutex> lock(state.mutex);
    state.phase = ApiPhase::kStopped;
    state.ui_runner.reset();
  }
  g_sink = nullptr;
  g_sink_context = nullptr;
  g_question_handler = nullptr;
  g_question_handler_context = nullptr;
}

void WatchEngineEvents() {
  ac_engine_set_event_sink(&OnEngineEvent, nullptr);
}

void Emit(std::string_view topic, base::DictValue payload) {
  if (!OnUiThread() || !g_sink || !CanDeliverCallback()) {
    return;
  }
  std::string name(topic);
  g_sink(g_sink_context, name.c_str(),
         arko::desktop::SerializeJson(payload).c_str());
}

std::optional<std::string> AskQuestion(const base::DictValue& question) {
  if (!OnUiThread() || !CanDeliverCallback() || !g_question_handler) {
    return std::nullopt;
  }
  std::string payload = arko::desktop::SerializeJson(question);
  AnswerSlot slot;
  QuestionRegistry& registry = Questions();
  uintptr_t token = 0;
  {
    std::lock_guard<std::mutex> lock(registry.mutex);
    do {
      token = registry.next_token++;
      if (token == 0) {
        token = registry.next_token++;
      }
    } while (registry.open.contains(token));
    registry.open.emplace(token, &slot);
  }
  struct ScopedClose {
    QuestionRegistry* registry;
    uintptr_t token;
    ~ScopedClose() {
      std::lock_guard<std::mutex> lock(registry->mutex);
      registry->open.erase(token);
    }
  } close_guard{&registry, token};
  g_question_handler(g_question_handler_context, payload.c_str(),
                     &OnQuestionAnswer, reinterpret_cast<void*>(token));
  if (!slot.answered) {
    return std::nullopt;
  }
  return std::move(slot.json);
}

base::DictValue Error(std::string_view message) {
  return arko::desktop::ErrorDict(message);
}

}
