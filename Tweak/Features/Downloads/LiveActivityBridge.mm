#import "LiveActivityBridge.h"
#import "../../Runtime/Localization.h"

#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <math.h>

typedef void (*YTKACELiveActivityUpdateFn)(const char *title,
                                           const char *stage,
                                           double progress);
typedef void (*YTKACELiveActivityFinishFn)(const char *title,
                                           const char *stage,
                                           BOOL success);

static YTKACELiveActivityUpdateFn YTKACEUpdateFn(void) {
    static YTKACELiveActivityUpdateFn fn;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [NSBundle.mainBundle.bundlePath
            stringByAppendingPathComponent:
                @"Frameworks/YTKACELiveActivityHelper.dylib"];
        void *handle = dlopen(path.UTF8String, RTLD_NOW | RTLD_LOCAL);
        if (handle != NULL) {
            fn = (YTKACELiveActivityUpdateFn)dlsym(
                handle, "YTKACELiveActivityStartOrUpdate");
        }
    });
    return fn;
}

static YTKACELiveActivityFinishFn YTKACEFinishFn(void) {
    static YTKACELiveActivityFinishFn fn;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [NSBundle.mainBundle.bundlePath
            stringByAppendingPathComponent:
                @"Frameworks/YTKACELiveActivityHelper.dylib"];
        void *handle = dlopen(path.UTF8String, RTLD_NOW | RTLD_LOCAL);
        if (handle != NULL) {
            fn = (YTKACELiveActivityFinishFn)dlsym(
                handle, "YTKACELiveActivityFinish");
        }
    });
    return fn;
}

// identifier -> @{title, stage, progress}
static NSMutableDictionary<NSString *, NSMutableDictionary *> *YTKACEJobs(void) {
    static NSMutableDictionary *jobs;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ jobs = [NSMutableDictionary dictionary]; });
    return jobs;
}

static void YTKACEPublish(BOOL force) {
    YTKACELiveActivityUpdateFn update = YTKACEUpdateFn();
    if (update == NULL) return;
    NSMutableDictionary *jobs = YTKACEJobs();
    if (jobs.count == 0) return;

    // ActivityKit budgets updates; publish at most once a second unless
    // the job set changed.
    static NSTimeInterval lastPublish;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (!force && now - lastPublish < 1.0) return;
    lastPublish = now;

    double total = 0;
    NSString *latestTitle = nil;
    NSString *latestStage = nil;
    for (NSMutableDictionary *job in jobs.allValues) {
        total += [job[@"progress"] doubleValue];
        latestTitle = job[@"title"];
        latestStage = job[@"stage"];
    }
    double progress = total / (double)jobs.count;
    NSString *title = jobs.count == 1
        ? latestTitle
        : [NSString stringWithFormat:YTKACELocalized(@"Downloading %lu items"),
                                     (unsigned long)jobs.count];
    update(title.UTF8String ?: "", latestStage.UTF8String ?: "", progress);
}

void YTKACELiveActivityJobBegan(NSString *identifier, NSString *title) {
    if (identifier.length == 0) return;
    YTKACEJobs()[identifier] = [@{
        @"title": title.length != 0 ? title : YTKACELocalized(@"YouTube Download"),
        @"stage": YTKACELocalized(@"Preparing"),
        @"progress": @0.0,
    } mutableCopy];
    YTKACEPublish(YES);
}

void YTKACELiveActivityJobUpdated(NSString *identifier, NSString *stage,
                                  double progress) {
    NSMutableDictionary *job = YTKACEJobs()[identifier];
    if (job == nil) return;
    if (stage.length != 0) job[@"stage"] = stage;
    double clamped = isfinite(progress) ? MIN(MAX(progress, 0.0), 1.0) : 0.0;
    job[@"progress"] = @(MAX([job[@"progress"] doubleValue], clamped));
    YTKACEPublish(NO);
}

void YTKACELiveActivityJobFinished(NSString *identifier, BOOL success,
                                   NSString *stage) {
    NSMutableDictionary *jobs = YTKACEJobs();
    NSMutableDictionary *job = jobs[identifier];
    if (job == nil) return;
    NSString *title = job[@"title"];
    [jobs removeObjectForKey:identifier];
    if (jobs.count != 0) {
        YTKACEPublish(YES);
        return;
    }
    YTKACELiveActivityFinishFn finish = YTKACEFinishFn();
    if (finish != NULL) {
        finish(title.UTF8String ?: "", stage.UTF8String ?: "", success);
    }
}
