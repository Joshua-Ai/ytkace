import ActivityKit
import Foundation

// C entry points called by the tweak (LiveActivityBridge.mm) via dlopen.
// ActivityKit has no Objective-C API, so this small Swift dylib is the
// bridge. One aggregate activity is kept for all active downloads.

private var currentActivity: Activity<DownloadActivityAttributes>?
private let lock = NSLock()

// After an app restart ActivityKit may still hold an activity this
// process never created. Adopt the first and end any extras so updates
// land on the visible activity instead of spawning duplicates.
@available(iOS 16.1, *)
private func reconciledActivity() -> Activity<DownloadActivityAttributes>? {
    lock.lock()
    let held = currentActivity
    lock.unlock()
    if let held { return held }
    let existing = Activity<DownloadActivityAttributes>.activities
    guard let first = existing.first else { return nil }
    lock.lock()
    currentActivity = first
    lock.unlock()
    for extra in existing.dropFirst() {
        Task { await extra.end(dismissalPolicy: .immediate) }
    }
    return first
}

private func makeState(_ title: UnsafePointer<CChar>?,
                       _ stage: UnsafePointer<CChar>?,
                       _ progress: Double,
                       finished: Bool,
                       success: Bool) -> DownloadActivityAttributes.ContentState {
    DownloadActivityAttributes.ContentState(
        title: title.map { String(cString: $0) } ?? "Download",
        stage: stage.map { String(cString: $0) } ?? "",
        progress: min(max(progress, 0), 1),
        finished: finished,
        success: success)
}

@_cdecl("YTKACELiveActivityStartOrUpdate")
public func YTKACELiveActivityStartOrUpdate(_ title: UnsafePointer<CChar>?,
                                            _ stage: UnsafePointer<CChar>?,
                                            _ progress: Double) {
    guard #available(iOS 16.1, *) else { return }
    let state = makeState(title, stage, progress, finished: false, success: false)
    if let existing = reconciledActivity() {
        Task { await existing.update(using: state) }
        return
    }
    guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
    do {
        let activity = try Activity.request(
            attributes: DownloadActivityAttributes(),
            contentState: state,
            pushType: nil)
        lock.lock()
        currentActivity = activity
        lock.unlock()
    } catch {
        // Live Activities disabled or system refused; the in-app card and
        // completion notification still cover progress.
    }
}

@_cdecl("YTKACELiveActivityFinish")
public func YTKACELiveActivityFinish(_ title: UnsafePointer<CChar>?,
                                     _ stage: UnsafePointer<CChar>?,
                                     _ success: Bool) {
    guard #available(iOS 16.1, *) else { return }
    let state = makeState(title, stage, success ? 1 : 0,
                          finished: true, success: success)
    let existing = reconciledActivity()
    lock.lock()
    currentActivity = nil
    lock.unlock()
    guard let existing else { return }
    Task {
        await existing.end(using: state,
                           dismissalPolicy: .after(Date().addingTimeInterval(4)))
    }
}
