import ActivityKit
import Foundation

// C entry points called by the tweak (LiveActivityBridge.mm) via dlopen.
// ActivityKit has no Objective-C API, so this small Swift dylib is the
// bridge. One aggregate activity is kept for all active downloads.

private var currentActivity: Activity<DownloadActivityAttributes>?
private let lock = NSLock()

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
    lock.lock()
    let existing = currentActivity
    lock.unlock()
    if let existing {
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
    lock.lock()
    let existing = currentActivity
    currentActivity = nil
    lock.unlock()
    guard let existing else { return }
    Task {
        await existing.end(using: state,
                           dismissalPolicy: .after(Date().addingTimeInterval(4)))
    }
}
