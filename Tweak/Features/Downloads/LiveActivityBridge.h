#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Drives one aggregate download Live Activity (lock screen) through the
// Swift helper dylib packaged in Frameworks/. No-ops when the helper or
// widget extension is not in the build (e.g. jailbreak deb installs).
FOUNDATION_EXPORT void YTKACELiveActivityJobBegan(NSString *identifier,
                                                  NSString *title);
FOUNDATION_EXPORT void YTKACELiveActivityJobUpdated(NSString *identifier,
                                                    NSString *stage,
                                                    double progress);
FOUNDATION_EXPORT void YTKACELiveActivityJobFinished(NSString *identifier,
                                                     BOOL success,
                                                     NSString *stage);

NS_ASSUME_NONNULL_END
