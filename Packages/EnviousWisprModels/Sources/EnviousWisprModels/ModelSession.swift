import Foundation

/// What a download session says. Handled one at a time, in the order it was said.
enum SessionEvent: Sendable {
  case progress(URLSessionDownloadTask, file: String, received: Int64)
  /// The whole file is here, not yet checked.
  case arrived(file: String)
  /// The server answered with something that is not the file.
  case refused(URLSessionDownloadTask, file: String)
  case stopped(URLSessionDownloadTask, file: String, Stop)
  case backgroundEventsHandled(session: String)
}

/// Why a file stopped before it was whole.
struct Stop: Sendable {
  /// We stopped it ourselves: a pause, a removal, or a second copy.
  var isOurOwn = false
  /// iOS ended it, as it does when the person force quits the app.
  var endedByIOS = false
  var resumeData: Data?
  var received: Int64 = 0
}

/// Sends on what the download sessions report. The one thing it does itself is keep a finished file,
/// which iOS deletes as soon as the report returns.
final class ModelSessionDelegate: NSObject, URLSessionDownloadDelegate {
  private let store: ModelStore
  private let events: AsyncStream<SessionEvent>.Continuation

  init(store: ModelStore, events: AsyncStream<SessionEvent>.Continuation) {
    self.store = store
    self.events = events
  }

  static func taskName(of file: Model.File, in model: Model) -> String {
    "\(model.revision)/\(file.name)"
  }

  /// Nil for a file of an older model.
  static func file(of task: URLSessionTask, in model: Model) -> Model.File? {
    model.files.first { taskName(of: $0, in: model) == task.taskDescription }
  }

  private static func isFile(_ status: Int?) -> Bool { status == 200 || status == 206 }

  /// Answers worth asking again after: too slow, too many, or a fault on the server's side.
  private static func isPassing(_ status: Int?) -> Bool {
    guard let status else { return false }
    return status == 408 || status == 429 || (500..<600).contains(status)
  }

  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
  ) {
    // An error page is not the file arriving.
    guard Self.isFile((downloadTask.response as? HTTPURLResponse)?.statusCode),
      let file = Self.file(of: downloadTask, in: store.model)
    else { return }
    events.yield(.progress(downloadTask, file: file.name, received: totalBytesWritten))
  }

  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {
    guard let file = Self.file(of: downloadTask, in: store.model) else { return }
    let status = (downloadTask.response as? HTTPURLResponse)?.statusCode
    guard Self.isFile(status) else {
      events.yield(
        Self.isPassing(status)
          ? .stopped(downloadTask, file: file.name, Stop())
          : .refused(downloadTask, file: file.name))
      return
    }
    do {
      try store.takeIn(location, as: file)
      events.yield(.arrived(file: file.name))
    } catch {
      events.yield(.stopped(downloadTask, file: file.name, Stop()))
    }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    guard let error = error as NSError?, let task = task as? URLSessionDownloadTask,
      let file = Self.file(of: task, in: store.model)
    else { return }
    let endedByIOS = error.userInfo[NSURLErrorBackgroundTaskCancelledReasonKey] != nil
    let stop = Stop(
      isOurOwn: !endedByIOS && error.domain == NSURLErrorDomain
        && error.code == NSURLErrorCancelled,
      endedByIOS: endedByIOS,
      resumeData: error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data,
      received: task.countOfBytesReceived)
    events.yield(.stopped(task, file: file.name, stop))
  }

  func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
    events.yield(.backgroundEventsHandled(session: session.configuration.identifier ?? ""))
  }
}
