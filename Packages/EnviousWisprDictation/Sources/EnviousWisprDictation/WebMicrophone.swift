import AVFAudio
import WebKit

#if canImport(UIKit)
  import UIKit

  /// Records inside a keyboard by way of a web view too small to see. The web view loads
  /// when the keyboard appears, but the microphone opens only on `start()`.
  @MainActor public final class WebMicrophone: NSObject, Microphone {
    public var onEvent: ((MicrophoneEvent) -> Void)?

    private let page: String
    private var webView: WKWebView?
    private weak var host: UIView?
    private var isLoaded = false
    private var take = 0
    private var isRecording = false
    /// The page was told to stop and has not answered yet.
    private var isStopping = false
    private var converter: (rate: Double, converter: PCMConverter)?

    public convenience init(host: UIView) {
      self.init(host: host, page: RecorderPage.html)
    }

    init(host: UIView, page: String) {
      self.host = host
      self.page = page
      super.init()
      load()
    }

    /// A web view runs only while it is on screen, so it follows the keyboard's current view.
    public func move(to host: UIView) {
      self.host = host
      if let webView { host.addSubview(webView) } else { load() }
    }

    public func start() {
      take += 1
      isRecording = true
      isStopping = false
      converter = nil
      if webView == nil { load() }
      if isLoaded { run("begin(\(take))") }
    }

    public func stop() {
      guard isRecording else { return }
      guard isLoaded else {
        isRecording = false
        onEvent?(.stopped)
        return
      }
      isStopping = true
      run("end(\(take), 'stopped')")
    }

    public func cancel() {
      isRecording = false
      take += 1
      if isStopping {
        // It may not hear this either, so the page goes, and the microphone with it.
        unload()
        load()
      } else if isLoaded {
        run("drop()")
      }
    }

    /// Off screen there is nobody to see that it listens: without this sign the page turns the
    /// microphone off by itself.
    public func keepAlive() {
      if isRecording, isLoaded, host?.window != nil { run("alive()") }
    }

    private func load() {
      guard let host else { return }
      let configuration = WKWebViewConfiguration()
      configuration.allowsInlineMediaPlayback = true
      configuration.mediaTypesRequiringUserActionForPlayback = []
      configuration.websiteDataStore = .nonPersistent()
      configuration.userContentController.add(Relay(self), name: RecorderPage.handler)
      let view = WKWebView(
        frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: configuration)
      view.uiDelegate = self
      view.navigationDelegate = self
      view.isUserInteractionEnabled = false
      view.isAccessibilityElement = false
      view.accessibilityElementsHidden = true
      view.alpha = 0.02
      host.addSubview(view)
      view.loadHTMLString(page, baseURL: URL(string: RecorderPage.origin))
      webView = view
    }

    private func unload() {
      guard let view = webView else { return }
      view.configuration.userContentController.removeScriptMessageHandler(
        forName: RecorderPage.handler)
      view.uiDelegate = nil
      view.navigationDelegate = nil
      view.stopLoading()
      view.removeFromSuperview()
      webView = nil
      isLoaded = false
      isStopping = false
    }

    private func run(_ script: String) {
      webView?.evaluateJavaScript(script)
    }

    fileprivate func receive(_ message: [String: Any]) {
      guard let kind = message["kind"] as? String else { return }
      if kind == "ready" {
        isLoaded = true
        onEvent?(.available(message["able"] as? Bool ?? false))
        if isRecording { run("begin(\(take))") }
        return
      }
      guard isRecording, message["take"] as? Int == take else { return }
      switch kind {
      case "audio":
        guard let encoded = message["pcm"] as? String, let pcm = Data(base64Encoded: encoded),
          let rate = message["rate"] as? Double
        else { return }
        guard let audio = try? normalized(pcm, rate: rate) else {
          cancel()
          onEvent?(.failed("audio format"))
          return
        }
        if !audio.isEmpty {
          onEvent?(.audio(audio, level: Float(message["level"] as? Double ?? 0)))
        }
      case "stopped", "interrupted":
        isRecording = false
        isStopping = false
        if let rest = try? converter?.converter.convert(nil) {
          onEvent?(.audio(SpeechAudio.data(from: rest), level: 0))
        }
        onEvent?(kind == "stopped" ? .stopped : .interrupted)
      case "failed":
        isRecording = false
        isStopping = false
        onEvent?(.failed(message["reason"] as? String ?? "unknown"))
      default:
        break
      }
    }

    private func normalized(_ pcm: Data, rate: Double) throws -> Data {
      if rate == SpeechAudio.sampleRate { return pcm }
      guard let input = SpeechAudio.format(sampleRate: rate),
        let output = SpeechAudio.format(sampleRate: SpeechAudio.sampleRate)
      else { throw SpeechFailure.unreadableAudio }
      if converter?.rate != rate {
        guard let made = PCMConverter(from: input, to: output) else {
          throw SpeechFailure.unreadableAudio
        }
        converter = (rate, made)
      }
      guard let buffer = SpeechAudio.buffer(from: pcm, format: input),
        let converted = try converter?.converter.convert(buffer)
      else { return Data() }
      return SpeechAudio.data(from: converted)
    }
  }

  extension WebMicrophone: WKUIDelegate, WKNavigationDelegate {
    public func webView(
      _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
      initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
      decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
      let isOurPage = frame.isMainFrame && RecorderPage.origin.contains("//\(origin.host)/")
      decisionHandler(type == .microphone && isOurPage && isRecording ? .grant : .deny)
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
      let wasRecording = isRecording
      isRecording = false
      unload()
      if wasRecording { onEvent?(.interrupted) }
      load()
    }
  }

  /// `WKUserContentController` keeps its handler alive; this keeps it from keeping us alive.
  private final class Relay: NSObject, WKScriptMessageHandler {
    weak var owner: WebMicrophone?
    init(_ owner: WebMicrophone) { self.owner = owner }

    func userContentController(
      _ controller: WKUserContentController, didReceive message: WKScriptMessage
    ) {
      guard message.name == RecorderPage.handler, message.frameInfo.isMainFrame,
        let body = message.body as? [String: Any]
      else { return }
      owner?.receive(body)
    }
  }
#endif
