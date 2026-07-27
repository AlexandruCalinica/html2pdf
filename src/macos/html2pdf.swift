import AppKit
import CoreFoundation
import Foundation
import WebKit

// Stamped by the Makefile at build time; keep this declaration on one line.
let html2pdfVersion = "dev"

private enum ExitCode: Int32 {
    case success = 0
    case failure = 1
    case usage = 2
}

private enum Input {
    case html(path: String)
    case url(URL)
}

private struct MessageError: Error {
    let code: String
    let message: String
}

private struct Margins {
    let top: Double
    let right: Double
    let bottom: Double
    let left: Double
}

private struct Options {
    let input: Input
    let outputPath: String
    let baseURL: URL?
    let pageSize: String
    let margins: Margins
    let timeoutSeconds: TimeInterval
    let readyExpression: String?
}

private func jsonEscape(_ value: String) -> String {
    var escaped = ""
    for character in value {
        switch character {
        case "\\":
            escaped += "\\\\"
        case "\"":
            escaped += "\\\""
        case "\n":
            escaped += "\\n"
        case "\r":
            escaped += "\\r"
        case "\t":
            escaped += "\\t"
        default:
            escaped.append(character)
        }
    }
    return escaped
}

private func diagnostic(level: String, code: String, message: String) {
    fputs("{\"level\":\"\(level)\",\"code\":\"\(code)\",\"message\":\"\(jsonEscape(message))\"}\n", stderr)
}

private final class Renderer: NSObject, WKNavigationDelegate {
    private let html: String?
    private let options: Options
    private var webView: WKWebView?
    private var timeoutTimer: Timer?
    private var completed = false
    private var succeeded = false

    init(html: String?, options: Options) {
        self.html = html
        self.options = options
        super.init()
    }

    func run() -> Int32 {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        let view = WKWebView(frame: pageFrame(), configuration: configuration)
        view.navigationDelegate = self
        webView = view

        timeoutTimer = Timer.scheduledTimer(withTimeInterval: options.timeoutSeconds, repeats: false) { [weak self] _ in
            self?.finish(.failure, "timeout", "conversion timed out")
        }

        switch options.input {
        case .html:
            view.loadHTMLString(html ?? "", baseURL: options.baseURL)
        case .url(let url):
            view.load(URLRequest(url: url))
        }

        RunLoop.main.run()
        return succeeded ? ExitCode.success.rawValue : ExitCode.failure.rawValue
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        waitForReadinessOrPrint(webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure, "load_failed", "failed to load input: \(error.localizedDescription)")
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure, "load_failed", "failed to load input: \(error.localizedDescription)")
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(.failure, "web_process_terminated", "WebKit web content process terminated")
    }

    private func waitForReadinessOrPrint(_ webView: WKWebView) {
        guard let expression = options.readyExpression else {
            createPDF(from: webView)
            return
        }

        pollReadiness(webView, expression: expression)
    }

    private func pollReadiness(_ webView: WKWebView, expression: String) {
        guard !completed else { return }

        webView.evaluateJavaScript("Boolean(\(expression))") { [weak self, weak webView] result, error in
            guard let self else { return }
            if let error {
                self.finish(.failure, "ready_failed", "readiness expression failed: \(error.localizedDescription)")
                return
            }

            if let ready = result as? Bool, ready {
                if let webView {
                    self.createPDF(from: webView)
                } else {
                    self.finish(.failure, "web_process_terminated", "WebKit view disappeared")
                }
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self, weak webView] in
                    guard let self, let webView else { return }
                    self.pollReadiness(webView, expression: expression)
                }
            }
        }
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
                    try self.verifyPDF(at: outputURL)
                    self.finish(.success, "", "")
                } catch let error as MessageError {
                    self.finish(.failure, error.code, error.message)
                } catch {
                    self.finish(.failure, "output_invalid", "failed to write or verify PDF: \(error.localizedDescription)")
                }
            case .failure(let error):
                self.finish(.failure, "print_failed", "failed to create PDF: \(error.localizedDescription)")
            }
        }
    }

    private func verifyPDF(at url: URL) throws {
        let data = try Data(contentsOf: url)
        guard data.count >= 4 else {
            throw MessageError(code: "output_invalid", message: "output file is empty or too small")
        }

        if Data(data.prefix(4)) != Data([0x25, 0x50, 0x44, 0x46]) {
            throw MessageError(code: "output_invalid", message: "output file does not start with %PDF")
        }
    }

    private func pageFrame() -> CGRect {
        switch options.pageSize.lowercased() {
        case "letter":
            return CGRect(x: 0, y: 0, width: 816, height: 1056)
        default:
            return CGRect(x: 0, y: 0, width: 794, height: 1123)
        }
    }

    private func finish(_ exitCode: ExitCode, _ code: String, _ message: String) {
        guard !completed else { return }
        completed = true
        succeeded = exitCode == .success
        timeoutTimer?.invalidate()
        timeoutTimer = nil

        if exitCode != .success {
            diagnostic(level: "error", code: code, message: message)
        }

        CFRunLoopStop(CFRunLoopGetMain())
    }
}

private func printUsage(_ executable: String) {
    fputs("Usage: \(executable) --input-html <path>|--input-url <url> --output <path> [options]\n", stderr)
    fputs("       \(executable) input.html output.pdf [base_uri]\n", stderr)
    fputs("  --version, -V              Print the version and exit\n", stderr)
}

private func parseOptions(_ arguments: [String]) -> Result<Options, MessageError> {
    let named = arguments.dropFirst().contains { $0.hasPrefix("--") }
    if !named {
        return parsePositionalOptions(arguments)
    }

    var inputHTML: String?
    var inputURL: URL?
    var outputPath: String?
    var baseURL: URL?
    var pageSize = "A4"
    var marginTop = 10.0
    var marginRight = 10.0
    var marginBottom = 10.0
    var marginLeft = 10.0
    var timeoutMs = 30_000.0
    var readyExpression: String?

    var index = 1
    while index < arguments.count {
        let option = arguments[index]
        if option == "--help" || option == "-h" {
            return .failure(MessageError(code: "usage", message: "help requested"))
        }

        guard index + 1 < arguments.count else {
            return .failure(MessageError(code: "usage", message: "missing value for \(option)"))
        }

        let value = arguments[index + 1]
        switch option {
        case "--input-html":
            inputHTML = value
        case "--input-url":
            guard let url = URL(string: value), url.scheme != nil else {
                return .failure(MessageError(code: "usage", message: "invalid --input-url"))
            }
            inputURL = url
        case "--output":
            outputPath = value
        case "--base-uri":
            guard let url = resolveBaseURL(value) else {
                return .failure(MessageError(code: "usage", message: "invalid --base-uri"))
            }
            baseURL = url
        case "--page-size":
            pageSize = value
        case "--margin-top":
            guard let parsed = parseNonNegativeDouble(value) else { return .failure(MessageError(code: "usage", message: "invalid --margin-top")) }
            marginTop = parsed
        case "--margin-right":
            guard let parsed = parseNonNegativeDouble(value) else { return .failure(MessageError(code: "usage", message: "invalid --margin-right")) }
            marginRight = parsed
        case "--margin-bottom":
            guard let parsed = parseNonNegativeDouble(value) else { return .failure(MessageError(code: "usage", message: "invalid --margin-bottom")) }
            marginBottom = parsed
        case "--margin-left":
            guard let parsed = parseNonNegativeDouble(value) else { return .failure(MessageError(code: "usage", message: "invalid --margin-left")) }
            marginLeft = parsed
        case "--timeout-ms":
            guard let parsed = Double(value), parsed > 0 else {
                return .failure(MessageError(code: "usage", message: "invalid --timeout-ms"))
            }
            timeoutMs = parsed
        case "--ready-expression":
            readyExpression = value
        default:
            return .failure(MessageError(code: "usage", message: "unknown option \(option)"))
        }

        index += 2
    }

    guard (inputHTML == nil) != (inputURL == nil) else {
        return .failure(MessageError(code: "usage", message: "provide exactly one of --input-html or --input-url"))
    }

    guard let outputPath else {
        return .failure(MessageError(code: "usage", message: "--output is required"))
    }

    let input: Input
    if let inputHTML {
        input = .html(path: inputHTML)
        if baseURL == nil {
            baseURL = URL(fileURLWithPath: inputHTML).deletingLastPathComponent()
        }
    } else if let inputURL {
        input = .url(inputURL)
    } else {
        return .failure(MessageError(code: "usage", message: "input is required"))
    }

    return .success(
        Options(
            input: input,
            outputPath: outputPath,
            baseURL: baseURL,
            pageSize: pageSize,
            margins: Margins(top: marginTop, right: marginRight, bottom: marginBottom, left: marginLeft),
            timeoutSeconds: timeoutMs / 1000.0,
            readyExpression: readyExpression
        )
    )
}

private func parsePositionalOptions(_ arguments: [String]) -> Result<Options, MessageError> {
    guard arguments.count >= 3 else {
        return .failure(MessageError(code: "usage", message: "missing required arguments"))
    }

    let inputPath = arguments[1]
    let outputPath = arguments[2]
    let baseURL = arguments.count > 3 ? resolveBaseURL(arguments[3]) : URL(fileURLWithPath: inputPath).deletingLastPathComponent()

    return .success(
        Options(
            input: .html(path: inputPath),
            outputPath: outputPath,
            baseURL: baseURL,
            pageSize: "A4",
            margins: Margins(top: 10, right: 10, bottom: 10, left: 10),
            timeoutSeconds: 30,
            readyExpression: nil
        )
    )
}

private func parseNonNegativeDouble(_ value: String) -> Double? {
    guard let parsed = Double(value), parsed >= 0 else {
        return nil
    }
    return parsed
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

private func readHTML(options: Options) -> Result<String?, MessageError> {
    switch options.input {
    case .url:
        return .success(nil)
    case .html(let path):
        do {
            return .success(try String(contentsOfFile: path, encoding: .utf8))
        } catch {
            return .failure(MessageError(code: "input_read_failed", message: "failed to read HTML file: \(path)"))
        }
    }
}

let arguments = CommandLine.arguments

if arguments.dropFirst().contains(where: { $0 == "--version" || $0 == "-V" }) {
    print("html2pdf \(html2pdfVersion)")
    exit(ExitCode.success.rawValue)
}

switch parseOptions(arguments) {
case .failure(let error):
    diagnostic(level: "error", code: error.code, message: error.message)
    printUsage(arguments.first ?? "html2pdf")
    exit(ExitCode.usage.rawValue)
case .success(let options):
    switch readHTML(options: options) {
    case .failure(let error):
        diagnostic(level: "error", code: error.code, message: error.message)
        exit(ExitCode.failure.rawValue)
    case .success(let html):
        NSApplication.shared.setActivationPolicy(.prohibited)
        let renderer = Renderer(html: html, options: options)
        exit(renderer.run())
    }
}
