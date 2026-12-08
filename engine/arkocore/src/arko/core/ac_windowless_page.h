// Copyright 2026 Ardia. Apache-2.0.

#ifndef ARKO_CORE_AC_WINDOWLESS_PAGE_H_
#define ARKO_CORE_AC_WINDOWLESS_PAGE_H_

namespace arkocore {

void InstallWindowlessPageGeometry();

struct WindowlessPageTotals {
  int given = 0;
  int missed = 0;
};

WindowlessPageTotals WindowlessPagesSoFar();

}

#endif
