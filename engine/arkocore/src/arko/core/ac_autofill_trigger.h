#ifndef ARKO_CORE_AC_AUTOFILL_TRIGGER_H_
#define ARKO_CORE_AC_AUTOFILL_TRIGGER_H_

namespace content {
class WebContents;
}

namespace arkocore {

void TrackAutofillFocus(content::WebContents* contents);
bool ShowAutofillSuggestions(content::WebContents* contents, bool passwords);

}

#endif
