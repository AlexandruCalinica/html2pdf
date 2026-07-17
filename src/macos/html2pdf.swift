import AppKit
import CoreFoundation
import Foundation
import WebKit

private enum ExitCode: Int32 {
    case success = 0
    case failure = 1
    case usage = 2
}

private struct MessageError: Error {
    let message: String
}

private struct Options {
    let inputPath: String
    let outputPath: String
    let baseURL: URL
    let timeoutSeconds: TimeInterval
}

private final class Renderer: NSObject, WKNavigationDelegate {
    private let html: String
    private let options: Options
    private var webView: WKWebView?
    private var timeoutTimer: Timer?
    private var completed = false
    private var succeeded = false

    init(html: String, options: Options) {
        self.html = html
        self.options = options
        super.init()
    }

    func run() -> Int32 {
        let configuration = WKWebViewConfiguration()
        configuration.preferences.javaScriptEnabled = true

        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 794, height: 1123), configuration: configuration)
        view.navigationDelegate = self
        webView = view

        timeoutTimer = Timer.scheduledTimer(withTimeInterval: options.timeoutSeconds, repeats: false) { [weak self] _ in
            self?.finish(.failure, "Timed out after \(Int(self?.options.timeoutSeconds ?? 0)) seconds")
        }

        view.loadHTMLString(html, baseURL: options.baseURL)
        RunLoop.main.run()

        return succeeded ? ExitCode.success.rawValue : ExitCode.failure.rawValue
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        createPDF(from: webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure, "Failed to load HTML: \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure, "Failed to load HTML: \(error.localizedDescription)")
    }

    private func createPDF(from webView: WKWebView) {
        let configuration = WKPDFConfiguration()
        configuration.rect = webView.bounds

        webView.createPDF(configuration: configuration) { [weak self] result in
            guard let self else { return }

            switch result {
            case .success(let data):
                do {
                    let outputURL = URL(fileURLWithPath: self.options.outputPath)
                    try data.write(to: outputURL, options: .atomic)
                    self.finish(.success, nil)
                } catch {
                    self.finish(.failure, "Failed to write PDF: \(error.localizedDescription)")
                }
            case .failure(let error):
                self.finish(.failure, "Failed to create PDF: \(error.localizedDescription)")
            }
        }
    }

    private func finish(_ exitCode: ExitCode, _ message: String?) {
        guard !completed else { return }
        completed = true
        succeeded = exitCode == .success
        timeoutTimer?.invalidate()
        timeoutTimer = nil

        if let message {
            fputs("\(message)\n", stderr)
        }

        CFRunLoopStop(CFRunLoopGetMain())
    }
}

private func printUsage(_ executable: String) {
    fputs("Usage: \(executable) input.html output.pdf [base_uri]\n", stderr)
}

private func parseOptions(_ arguments: [String]) -> Result<Options, MessageError> {
    guard arguments.count >= 3 else {
        return .failure(MessageError(message: "missing required arguments"))
    }

    let inputPath = arguments[1]
    let outputPath = arguments[2]
    let baseURL: URL

    if arguments.count > 3 {
        guard let parsedBaseURL = resolveBaseURL(arguments[3]) else {
            return .failure(MessageError(message: "invalid base_uri: \(arguments[3])"))
        }
        baseURL = parsedBaseURL
    } else {
        let inputURL = URL(fileURLWithPath: inputPath)
        baseURL = inputURL.deletingLastPathComponent()
    }

    return .success(Options(inputPath: inputPath, outputPath: outputPath, baseURL: baseURL, timeoutSeconds: 30))
}

private func resolveBaseURL(_ value: String) -> URL? {
    if let url = URL(string: value), url.scheme != nil {
        return url
    }

    let url = URL(fileURLWithPath: value)
    var isDirectory: ObjCBool = false
    if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
        return url
    }

    return url.deletingLastPathComponent()
}

private func readHTML(path: String) -> Result<String, MessageError> {
    do {
        return .success(try String(contentsOfFile: path, encoding: .utf8))
    } catch {
        return .failure(MessageError(message: "Failed to read HTML file: \(path)"))
    }
}

let arguments = CommandLine.arguments

switch parseOptions(arguments) {
case .failure(let error):
    if !error.message.isEmpty {
        fputs("\(error.message)\n", stderr)
    }
    printUsage(arguments.first ?? "html2pdf")
    exit(ExitCode.usage.rawValue)
case .success(let options):
    switch readHTML(path: options.inputPath) {
    case .failure(let error):
        fputs("\(error.message)\n", stderr)
        exit(ExitCode.failure.rawValue)
    case .success(let html):
        NSApplication.shared.setActivationPolicy(.prohibited)
        let renderer = Renderer(html: html, options: options)
        exit(renderer.run())
    }
}
