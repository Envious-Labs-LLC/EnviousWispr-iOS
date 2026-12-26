import Network

/// How the iPhone is connected, as far as a large download cares.
public struct NetworkPath: Equatable, Sendable {
  public var isOnline: Bool
  public var usesWiFi: Bool
  public var usesCellular: Bool
  /// Cellular data, or another phone's hotspot.
  public var isExpensive: Bool
  /// Low Data Mode is on.
  public var isConstrained: Bool

  public init(
    isOnline: Bool = true, usesWiFi: Bool = true, usesCellular: Bool = false,
    isExpensive: Bool = false, isConstrained: Bool = false
  ) {
    self.isOnline = isOnline
    self.usesWiFi = usesWiFi
    self.usesCellular = usesCellular
    self.isExpensive = isExpensive
    self.isConstrained = isConstrained
  }

  /// The connection now, and each change to it.
  public static func live() -> AsyncStream<NetworkPath> {
    AsyncStream { continuation in
      let monitor = NWPathMonitor()
      monitor.pathUpdateHandler = { path in
        continuation.yield(
          NetworkPath(
            isOnline: path.status == .satisfied,
            usesWiFi: path.usesInterfaceType(.wifi),
            usesCellular: path.usesInterfaceType(.cellular),
            isExpensive: path.isExpensive,
            isConstrained: path.isConstrained))
      }
      continuation.onTermination = { _ in monitor.cancel() }
      monitor.start(queue: .global(qos: .utility))
    }
  }
}
