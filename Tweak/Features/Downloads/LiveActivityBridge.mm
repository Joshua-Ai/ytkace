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

// Batch tallies since the current activity began, so the finish state
// reports every job, not just the last one to end.
static NSUInteger YTKACESucceeded;
static NSUInteger YTKACEFailed;
static NSUInteger YTKACECancelled;
static double YTKACEPublishedProgress;
static NSUInteger YTKACEPublishGeneration;

static void YTKACEPublish(BOOL force) {
    YTKACELiveActivityUpdateFn update = YTKACEUpdateFn();
    if (update == NULL) return;
    NSMutableDictionary *jobs = YTKACEJobs();
    if (jobs.count == 0) return;

    // ActivityKit budgets updates; publish at most once a second unless
    // the job set changed. A throttled update is not dropped: a trailing
    // publish fires when the window opens so the last progress lands.
    static NSTimeInterval lastPublish;
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    if (!force && now - lastPublish < 1.0) {
        NSUInteger generation = ++YTKACEPublishGeneration;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)((1.0 - (now - lastPublish)) * NSEC_PER_SEC)),
            dispatch_get_main_queue(), ^{
            if (generation == YTKACEPublishGeneration) YTKACEPublish(YES);
        });
        return;
    }
    YTKACEPublishGeneration++;
    lastPublish = now;

    double total = 0;
    NSString *latestTitle = nil;
    NSString *latestStage = nil;
    for (NSMutableDictionary *job in jobs.allValues) {
        total += [job[@"progress"] doubleValue];
        latestTitle = job[@"title"];
        latestStage = job[@"stage"];
    }
    // Finished jobs count as complete, and the bar never moves backwards
    // when a new job joins the batch.
    NSUInteger done = YTKACESucceeded + YTKACEFailed + YTKACECancelled;
    double progress = (total + (double)done) / (double)(jobs.count + done);
    progress = MAX(YTKACEPublishedProgress, MIN(progress, 1.0));
    YTKACEPublishedProgress = progress;
    NSString *title = jobs.count == 1 && done == 0
        ? latestTitle
        : [NSString stringWithFormat:YTKACELocalized(@"Downloading %lu items"),
                                     (unsigned long)(jobs.count + done)];
    update(title.UTF8String ?: "", latestStage.UTF8String ?: "", progress);
}

void YTKACELiveActivityJobBegan(NSString *identifier, NSString *title) {
    if (identifier.length == 0) return;
    if (YTKACEJobs().count == 0 &&
        YTKACESucceeded + YTKACEFailed + YTKACECancelled == 0) {
        YTKACEPublishedProgress = 0.0;
    }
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
    BOOL cancelled = !success &&
        [stage isEqualToString:YTKACELocalized(@"Cancelled")];
    if (success) YTKACESucceeded++;
    else if (cancelled) YTKACECancelled++;
    else YTKACEFailed++;
    [jobs removeObjectForKey:identifier];
    if (jobs.count != 0) {
        YTKACEPublish(YES);
        return;
    }
    NSUInteger total = YTKACESucceeded + YTKACEFailed + YTKACECancelled;
    BOOL allSucceeded = YTKACEFailed == 0 && YTKACECancelled == 0;
    NSString *summary = stage;
    NSString *finishTitle = title;
    if (total > 1) {
        finishTitle = [NSString stringWithFormat:
            YTKACELocalized(@"Downloading %lu items"), (unsigned long)total];
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        if (YTKACESucceeded != 0) [parts addObject:[NSString stringWithFormat:
            YTKACELocalized(@"%lu complete"), (unsigned long)YTKACESucceeded]];
        if (YTKACEFailed != 0) [parts addObject:[NSString stringWithFormat:
            YTKACELocalized(@"%lu failed"), (unsigned long)YTKACEFailed]];
        if (YTKACECancelled != 0) [parts addObject:[NSString stringWithFormat:
            YTKACELocalized(@"%lu cancelled"), (unsigned long)YTKACECancelled]];
        summary = [parts componentsJoinedByString:@" · "];
    }
    YTKACESucceeded = YTKACEFailed = YTKACECancelled = 0;
    YTKACEPublishedProgress = 0.0;
    YTKACEPublishGeneration++;
    YTKACELiveActivityFinishFn finish = YTKACEFinishFn();
    if (finish != NULL) {
        finish(finishTitle.UTF8String ?: "", summary.UTF8String ?: "",
               allSucceeded);
    }
}
