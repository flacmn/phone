import Flutter
import Foundation

/// Computers running flacmn on the home network, found over Bonjour (`_flacmn._tcp`), for receiving albums. Browsing
/// runs only while Dart listens (the Receive screen is open). Each one is sent as id, name, host (an IPv4 address when
/// there is one) and port.
final class Computers: NSObject, FlutterStreamHandler, NetServiceBrowserDelegate, NetServiceDelegate {
  private var browser: NetServiceBrowser?
  private var resolving: [NetService] = []
  private var found: [String: [String: Any]] = [:]   // Bonjour service name -> the computer
  private var events: FlutterEventSink?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    self.events = events
    stop()
    let b = NetServiceBrowser()
    b.delegate = self
    b.searchForServices(ofType: "_flacmn._tcp.", inDomain: "local.")
    browser = b
    send()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    stop()
    events = nil
    return nil
  }

  private func stop() {
    browser?.stop()
    browser = nil
    resolving.forEach { $0.stop() }
    resolving = []
    found = [:]
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
    resolving.append(service)
    service.delegate = self
    service.resolve(withTimeout: 5)
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
    resolving.removeAll { $0 == service }
    found[service.name] = nil
    send()
  }

  func netServiceDidResolveAddress(_ service: NetService) {
    guard service.port > 0 else { return }
    var txt: [String: String] = [:]
    if let data = service.txtRecordData() {
      for (k, v) in NetService.dictionary(fromTXTRecord: data) { txt[k] = String(data: v, encoding: .utf8) }
    }
    let host = Computers.ipv4(service.addresses ?? []) ?? service.hostName ?? ""
    found[service.name] = ["id": txt["id"] ?? service.name, "name": txt["name"] ?? service.name, "host": host,
                           "port": service.port, "kind": txt["kind"] ?? ""]
    send()
  }

  private func send() {
    events?(Array(found.values))
  }

  private static func ipv4(_ addresses: [Data]) -> String? {
    for data in addresses {
      let s: String? = data.withUnsafeBytes { raw in
        guard let sa = raw.baseAddress?.assumingMemoryBound(to: sockaddr.self),
              sa.pointee.sa_family == sa_family_t(AF_INET) else { return nil }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(sa, socklen_t(data.count), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0
        else { return nil }
        return String(cString: host)
      }
      if let s { return s }
    }
    return nil
  }
}
