#ifndef ARKO_WIN_API_H_
#define ARKO_WIN_API_H_

#include <string_view>

#include "base/functional/callback.h"
#include "base/values.h"
#include "arko/win/public/EngineApi.h"

namespace arko_win {

using Reply = base::OnceCallback<void(base::DictValue)>;

const ArkoEngineApi* EngineApi();

void WatchEngineEvents();

void Emit(std::string_view topic, base::DictValue payload);

base::DictValue Error(std::string_view message);

}

#endif
