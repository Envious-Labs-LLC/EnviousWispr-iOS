import Foundation

/// Memory tier for advisory in-app model-unload guidance based on physical RAM.
public enum DeviceMemoryTier: String, Codable, Equatable, Sendable {
  case constrained
  case standard
  case ample
}

/// Free disk headroom classification for on-device speech and EG-1 assets.
public enum DeviceStorageStatus: String, Codable, Equatable, Sendable {
  case adequate
  case tight
  case unknown
}

/// Result of evaluating device RAM, free storage, and optional observed keyboard memory telemetry.
public struct DeviceCapabilityAssessment: Equatable, Sendable {
  public let ramBytes: Int64
  public let freeDiskBytes: Int64?
  public let memoryTier: DeviceMemoryTier
  public let storageStatus: DeviceStorageStatus
  public let recommendedUnloadPolicy: ModelUnloadPolicy
  public let recordedKeyboardLimitMB: Int?
  public let recordedKeyboardPeakMB: Int?

  public init(
    ramBytes: Int64,
    freeDiskBytes: Int64?,
    memoryTier: DeviceMemoryTier,
    storageStatus: DeviceStorageStatus,
    recommendedUnloadPolicy: ModelUnloadPolicy,
    recordedKeyboardLimitMB: Int?,
    recordedKeyboardPeakMB: Int?
  ) {
    self.ramBytes = ramBytes
    self.freeDiskBytes = freeDiskBytes
    self.memoryTier = memoryTier
    self.storageStatus = storageStatus
    self.recommendedUnloadPolicy = recommendedUnloadPolicy
    self.recordedKeyboardLimitMB = recordedKeyboardLimitMB
    self.recordedKeyboardPeakMB = recordedKeyboardPeakMB
  }

  public var isConstrainedMemory: Bool {
    memoryTier == .constrained
  }

  public var hasTightStorage: Bool {
    storageStatus == .tight
  }

  public var needsAttention: Bool {
    isConstrainedMemory || hasTightStorage
  }

  public func isRecommendedPolicy(_ policy: ModelUnloadPolicy) -> Bool {
    policy == recommendedUnloadPolicy
  }
}

/// Pure, platform-agnostic capability evaluator for local setup guidance.
/// Never queries filesystem capacity APIs directly so extensions linking EnviousWisprCore
/// stay isolated from disk-space privacy categories.
public enum DeviceCapabilityAdvisor {
  /// 4.5 GiB in IEC bytes (physical RAM is reported in binary multiples).
  public static let constrainedMemoryCeilingBytes: Int64 = 9 * (1 << 29)
  /// 7.5 GiB in IEC bytes (physical RAM is reported in binary multiples).
  public static let ampleMemoryFloorBytes: Int64 = 15 * (1 << 29)
  /// 1.5 GB in SI bytes (matching Apple storage reporting and EG-1 download sizing)
  /// for EG-1 and on-device Speech asset headroom.
  public static let minimumRecommendedFreeDiskBytes: Int64 = 1_500_000_000

  public static func evaluate(
    ramBytes: Int64,
    freeDiskBytes: Int64?,
    recordedKeyboardLimitMB: Int? = nil,
    recordedKeyboardPeakMB: Int? = nil
  ) -> DeviceCapabilityAssessment {
    let clampedRAM = max(0, ramBytes)
    let memoryTier: DeviceMemoryTier
    let recommendedUnloadPolicy: ModelUnloadPolicy

    if clampedRAM <= constrainedMemoryCeilingBytes {
      memoryTier = .constrained
      recommendedUnloadPolicy = .immediate
    } else if clampedRAM < ampleMemoryFloorBytes {
      memoryTier = .standard
      recommendedUnloadPolicy = .oneMinute
    } else {
      memoryTier = .ample
      recommendedUnloadPolicy = .fiveMinutes
    }

    let sanitizedDiskBytes: Int64?
    let storageStatus: DeviceStorageStatus
    if let freeDiskBytes, freeDiskBytes >= 0 {
      sanitizedDiskBytes = freeDiskBytes
      storageStatus = freeDiskBytes < minimumRecommendedFreeDiskBytes ? .tight : .adequate
    } else {
      sanitizedDiskBytes = nil
      storageStatus = .unknown
    }

    let sanitizedLimitMB = recordedKeyboardLimitMB.flatMap { $0 > 0 ? $0 : nil }
    let sanitizedPeakMB = recordedKeyboardPeakMB.flatMap { $0 > 0 ? $0 : nil }

    return DeviceCapabilityAssessment(
      ramBytes: clampedRAM,
      freeDiskBytes: sanitizedDiskBytes,
      memoryTier: memoryTier,
      storageStatus: storageStatus,
      recommendedUnloadPolicy: recommendedUnloadPolicy,
      recordedKeyboardLimitMB: sanitizedLimitMB,
      recordedKeyboardPeakMB: sanitizedPeakMB
    )
  }
}
