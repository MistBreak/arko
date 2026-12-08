#ifndef ARKO_CORE_ARKOCORE_API_INTERNAL_H_
#define ARKO_CORE_ARKOCORE_API_INTERNAL_H_

#import "arko/core/public/ArkoCore.h"

#include <string>

#include "base/functional/callback_forward.h"

class Profile;

namespace arkocore {

extern id<ArkoCoreEngineDelegate> __strong g_delegate;
extern ArkoCoreEngine* __strong g_engine;

NSString* NS(const std::string& s);
NSString* NS(const std::u16string& s);

void WhenProfileGone(Profile* profile, base::OnceClosure done);

}

#endif
