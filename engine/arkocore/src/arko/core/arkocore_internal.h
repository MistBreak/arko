#ifndef ARKO_CORE_ARKOCORE_INTERNAL_H_
#define ARKO_CORE_ARKOCORE_INTERNAL_H_

#import "arko/core/public/ArkoCore.h"

class Profile;

namespace base {
class FilePath;
}

namespace content {
class WebContents;
}

namespace arkocore {
class WindowHost;

void NoteProfileDying(Profile* profile);
bool IsProfileDying(const Profile* profile);
Profile* DyingProfileAt(const base::FilePath& path);
void NoteProfileDeleting(Profile* profile);
bool IsProfileDeleting(const Profile* profile);
}

@interface ArkoCoreProfile ()
+ (ArkoCoreProfile*)wrapperFor:(Profile*)profile;
@property(readonly) Profile* chromeProfile;
@end

@interface ArkoCoreTab ()
- (instancetype)initWithContents:(content::WebContents*)contents;
@property(readonly) content::WebContents* contents;
- (void)contentsDestroyed;
- (void)notify:(SEL)selector;
@end

@interface ArkoCoreWindow ()
@property(readonly) arkocore::WindowHost* host;
@end

#endif
