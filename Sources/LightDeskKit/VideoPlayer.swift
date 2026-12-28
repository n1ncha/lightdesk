import LightDeskCore
import SwiftUI
import WebKit

/// Plays a YouTube video with YouTube's own web player, and reports where it is ten times a second.
@MainActor
final class VideoPlayer: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    struct Report {
        var time = 0.0
        var isPlaying = false
        var rate = 1.0
        var duration = 0.0
        var title = ""
    }

    var onReport: (Report) -> Void = { _ in }
    var onProblem: (String) -> Void = { _ in }
    private var videoID: String?

    private(set) lazy var webView: WKWebView = {
        let settings = WKWebViewConfiguration()
        settings.allowsInlineMediaPlayback = true
        settings.mediaTypesRequiringUserActionForPlayback = []
        settings.userContentController.add(self, name: "desk")
        let view = WKWebView(frame: .zero, configuration: settings)
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.isScrollEnabled = false
        view.navigationDelegate = self
        return view
    }()

    func load(_ id: String) {
        guard id != videoID, Song.videoID(from: id) == id else { return }
        videoID = id
        // YouTube refuses to play (error 153) unless the app says who it is with a web address.
        let name = (Bundle.main.bundleIdentifier ?? "com.example.lightdesk").lowercased()
        webView.loadHTMLString(Self.page(id), baseURL: URL(string: "https://\(name)"))
    }

    /// Loads the video again after a problem.
    func reload() {
        guard let id = videoID else { return }
        videoID = nil
        load(id)
    }

    func unload() {
        guard videoID != nil else { return }
        videoID = nil
        webView.loadHTMLString("", baseURL: nil)
    }

    func play() { run("player.playVideo()") }
    func pause() { run("player.pauseVideo()") }
    func seek(to time: Double) { run("player.seekTo(\(max(0, time)), true); send()") }

    private func run(_ script: String) {
        guard videoID != nil else { return }
        webView.evaluateJavaScript("if (ready) { \(script) }; 0", completionHandler: nil)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard videoID != nil, let body = message.body as? [String: Any] else { return }
        func number(_ key: String) -> Double { (body[key] as? NSNumber)?.doubleValue ?? 0 }
        if body["error"] != nil {
            onProblem(Self.explain(Int(number("error"))))
            return
        }
        onReport(Report(time: number("time"), isPlaying: number("state") == 1, rate: number("rate"),
                        duration: number("duration"), title: body["title"] as? String ?? ""))
    }

    /// Links inside the player would replace the page, so only our own page may load.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        let isTap = navigationAction.navigationType == .linkActivated
        let isMain = navigationAction.targetFrame?.isMainFrame ?? true
        decisionHandler(isTap && isMain ? .cancel : .allow)
    }

    private static func explain(_ code: Int) -> String {
        switch code {
        case -1: "YouTube can't be reached. Check the iPad's internet connection."
        case 100: "This video was removed or is private."
        case 101, 150: "The owner of this video doesn't let it play inside other apps. Try another upload of the song, such as a lyric video."
        case 153: "YouTube didn't accept the app (error 153)."
        default: "YouTube couldn't play this video (error \(code))."
        }
    }

    private static func page(_ id: String) -> String {
        """
        <!DOCTYPE html><html><head>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html, body, #player { margin: 0; width: 100%; height: 100%; background: #000; overflow: hidden; border: 0; }</style>
        </head><body><div id="player"></div><script>
        var player, ready = false;
        function post(m) { window.webkit.messageHandlers.desk.postMessage(m); }
        function send() {
          if (!ready) return;
          post({ time: player.getCurrentTime() || 0, state: player.getPlayerState(), rate: player.getPlaybackRate() || 1,
                 duration: player.getDuration() || 0, title: (player.getVideoData() || {}).title || "" });
        }
        function onYouTubeIframeAPIReady() {
          player = new YT.Player("player", {
            width: "100%", height: "100%", videoId: "\(id)",
            playerVars: { playsinline: 1, rel: 0, origin: location.origin },
            events: {
              onReady: function () { ready = true; send(); setInterval(send, 100); },
              onStateChange: send, onPlaybackRateChange: send,
              onError: function (e) { post({ error: e.data }); }
            }
          });
        }
        </script><script src="https://www.youtube.com/iframe_api" onerror="post({ error: -1 })"></script></body></html>
        """
    }
}

struct VideoView: UIViewRepresentable {
    let player: VideoPlayer
    func makeUIView(context: Context) -> WKWebView { player.webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
