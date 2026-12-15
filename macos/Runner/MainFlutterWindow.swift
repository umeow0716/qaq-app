import Cocoa
import FlutterMacOS
import Network
import WebKit

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let channel = FlutterMethodChannel(
      name: "qaq/global", binaryMessenger: flutterViewController.engine.binaryMessenger)
    let vpnTransport = VPNURLSessionTransport()
    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "vpn_http_request":
        vpnTransport.fetch(call, result: result)
      case "cancel_vpn_http_request":
        vpnTransport.cancel(call.arguments as? Int)
        result(nil)
      case "reveal_download":
        guard let path = call.arguments as? String else {
          result(FlutterError(code: "INVALID_DOWNLOAD_PATH", message: nil, details: nil))
          return
        }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        result(nil)
      case "set_webview_cookie":
        Self.setWebViewCookie(call, result: result)
      case "set_webview_proxy_override", "clear_webview_proxy_override":
        Self.configureWebViewProxy(call, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    super.awakeFromNib()
  }

  private static func configureWebViewProxy(_ call: FlutterMethodCall, result: FlutterResult) {
    guard #available(macOS 14.0, *) else {
      if call.method == "clear_webview_proxy_override" { result(nil); return }
      result(FlutterError(code: "UNSUPPORTED_MACOS", message: "WebView proxy requires macOS 14.", details: nil))
      return
    }
    let store = WKWebsiteDataStore.default()
    if call.method == "clear_webview_proxy_override" {
      store.proxyConfigurations = []
      result(nil)
      return
    }
    guard let arguments = call.arguments as? [String: Any],
      let rawPort = arguments["port"] as? UInt16,
      let port = NWEndpoint.Port(rawValue: rawPort),
      let hosts = arguments["hosts"] as? [String], !hosts.isEmpty
    else {
      result(FlutterError(code: "INVALID_PROXY", message: "A port and matching hosts are required.", details: nil))
      return
    }
    var proxy = ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: port))
    proxy.matchDomains = hosts
    store.proxyConfigurations = [proxy]
    result(nil)
  }

  private static func setWebViewCookie(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard
      let arguments = call.arguments as? [String: Any],
      let url = arguments["url"] as? String,
      let name = arguments["name"] as? String,
      let value = arguments["value"] as? String,
      let path = arguments["path"] as? String
    else {
      result(
        FlutterError(
          code: "INVALID_COOKIE_ARGUMENTS",
          message: "A cookie URL, name, value and path are required.",
          details: nil
        )
      )
      return
    }

    var properties: [HTTPCookiePropertyKey: Any] = [
      .originURL: url,
      .name: name,
      .value: value,
      .path: path,
    ]

    if let domain = arguments["domain"] as? String {
      properties[.domain] = domain
    }
    if let expiresDate = arguments["expiresDate"] as? NSNumber {
      properties[.expires] = Date(timeIntervalSince1970: expiresDate.doubleValue / 1000.0)
    }
    if let maxAge = arguments["maxAge"] as? NSNumber {
      properties[.maximumAge] = maxAge.stringValue
    }
    if arguments["isSecure"] as? Bool == true {
      properties[.secure] = "TRUE"
    }
    if arguments["isHttpOnly"] as? Bool == true {
      properties[HTTPCookiePropertyKey("HttpOnly")] = "YES"
    }

    guard let cookie = HTTPCookie(properties: properties) else {
      result(false)
      return
    }

    WKWebsiteDataStore.default().httpCookieStore.setCookie(cookie) {
      result(true)
    }
  }

}

/// URLSession handles TLS and CONNECT. Dio retains redirects and cookies.
private final class VPNURLSessionTransport: NSObject, URLSessionTaskDelegate {
  // Flutter invokes channel handlers on the main thread.
  private var tasks: [Int: URLSessionDownloadTask] = [:]

  func fetch(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard #available(macOS 14.0, *) else {
      result(FlutterError(code: "UNSUPPORTED_MACOS", message: "The native VPN proxy requires macOS 14.", details: nil))
      return
    }
    guard let arguments = call.arguments as? [String: Any],
      let id = arguments["id"] as? Int,
      let rawPort = arguments["port"] as? UInt16,
      let port = NWEndpoint.Port(rawValue: rawPort),
      let address = arguments["url"] as? String,
      let url = URL(string: address),
      let method = arguments["method"] as? String,
      let headers = arguments["headers"] as? [String: String]
    else {
      result(FlutterError(code: "INVALID_VPN_HTTP_REQUEST", message: "Invalid URLSession request.", details: nil))
      return
    }

    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpShouldSetCookies = false
    configuration.httpCookieStorage = nil
    configuration.urlCredentialStorage = nil
    configuration.urlCache = nil
    configuration.proxyConfigurations = [
      ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: port))
    ]
    if let timeout = arguments["timeoutMs"] as? Int, timeout > 0 {
      configuration.timeoutIntervalForRequest = Double(timeout) / 1000
    }

    var request = URLRequest(url: url)
    request.httpMethod = method
    request.allHTTPHeaderFields = headers
    request.httpBody = (arguments["body"] as? FlutterStandardTypedData)?.data

    let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    let task = session.downloadTask(with: request) { location, response, error in
      let reply: Any
      if let error = error as NSError? {
        let code = error.domain == NSURLErrorDomain && error.code == NSURLErrorTimedOut
          ? "VPN_HTTP_TIMEOUT" : "VPN_HTTP_FAILED"
        reply = FlutterError(code: code, message: error.localizedDescription, details: nil)
      } else if let location = location, let response = response as? HTTPURLResponse {
        do {
          // URLSession owns its temporary file only until this callback returns.
          let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
          try FileManager.default.moveItem(at: location, to: destination)
          var responseHeaders: [String: String] = [:]
          for (key, value) in response.allHeaderFields {
            responseHeaders[String(describing: key)] = String(describing: value)
          }
          reply = ["path": destination.path, "status": response.statusCode, "headers": responseHeaders]
        } catch {
          reply = FlutterError(code: "VPN_HTTP_FAILED", message: error.localizedDescription, details: nil)
        }
      } else {
        reply = FlutterError(code: "VPN_HTTP_FAILED", message: "URLSession returned no HTTP response.", details: nil)
      }
      session.finishTasksAndInvalidate()
      DispatchQueue.main.async {
        self.tasks.removeValue(forKey: id)
        result(reply)
      }
    }
    tasks[id] = task
    task.resume()
  }

  func cancel(_ id: Int?) {
    if let id = id { tasks[id]?.cancel() }
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}
