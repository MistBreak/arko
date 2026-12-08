#ifndef ARKO_WIN_PROFILE_OPS_H_
#define ARKO_WIN_PROFILE_OPS_H_

#include "arko/win/api.h"
#include "base/values.h"

namespace arko_win {

void RunProfileOp(base::DictValue args, Reply reply);

}

#endif
