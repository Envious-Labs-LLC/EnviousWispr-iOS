import Foundation
import Testing

@testable import EnviousWisprCore

@Suite("DeviceCapabilityAdvisor")
struct DeviceCapabilityAdvisorTests {
  private static let oneGiB: Int64 = 1 << 30

  @Test("RAM at or below 4.5 GiB is constrained and recommends immediate unload")
  func constrainedMemoryTierAndBoundary() {
    let fourGiB = DeviceCapabilityAdvisor.evaluate(
      ramBytes: 4 * Self.oneGiB,
      freeDiskBytes: 10_000_000_000
    )
    #expect(fourGiB.memoryTier == .constrained)
    #expect(fourGiB.recommendedUnloadPolicy == .immediate)
    #expect(fourGiB.isConstrainedMemory)
    #expect(fourGiB.needsAttention)
    #expect(fourGiB.isRecommendedPolicy(.immediate))
    #expect(!fourGiB.isRecommendedPolicy(.oneMinute))

    let exactCeiling = DeviceCapabilityAdvisor.evaluate(
      ramBytes: DeviceCapabilityAdvisor.constrainedMemoryCeilingBytes,
      freeDiskBytes: 10_000_000_000
    )
    #expect(exactCeiling.memoryTier == .constrained)
    #expect(exactCeiling.recommendedUnloadPolicy == .immediate)

    let zeroRAM = DeviceCapabilityAdvisor.evaluate(ramBytes: 0, freeDiskBytes: nil)
    #expect(zeroRAM.ramBytes == 0)
    #expect(zeroRAM.memoryTier == .constrained)
    #expect(zeroRAM.recommendedUnloadPolicy == .immediate)

    let negativeRAM = DeviceCapabilityAdvisor.evaluate(ramBytes: -512, freeDiskBytes: nil)
    #expect(negativeRAM.ramBytes == 0)
    #expect(negativeRAM.memoryTier == .constrained)
  }

  @Test("RAM between 4.5 GiB and 7.5 GiB is standard and recommends one minute")
  func standardMemoryTierAndBoundaries() {
    let justAboveCeiling = DeviceCapabilityAdvisor.evaluate(
      ramBytes: DeviceCapabilityAdvisor.constrainedMemoryCeilingBytes + 1,
      freeDiskBytes: 10_000_000_000
    )
    #expect(justAboveCeiling.memoryTier == .standard)
    #expect(justAboveCeiling.recommendedUnloadPolicy == .oneMinute)
    #expect(!justAboveCeiling.isConstrainedMemory)
    #expect(!justAboveCeiling.needsAttention)

    let sixGiB = DeviceCapabilityAdvisor.evaluate(
      ramBytes: 6 * Self.oneGiB,
      freeDiskBytes: 5_000_000_000
    )
    #expect(sixGiB.memoryTier == .standard)
    #expect(sixGiB.recommendedUnloadPolicy == .oneMinute)
    #expect(sixGiB.isRecommendedPolicy(.oneMinute))

    let justBelowAmple = DeviceCapabilityAdvisor.evaluate(
      ramBytes: DeviceCapabilityAdvisor.ampleMemoryFloorBytes - 1,
      freeDiskBytes: 5_000_000_000
    )
    #expect(justBelowAmple.memoryTier == .standard)
    #expect(justBelowAmple.recommendedUnloadPolicy == .oneMinute)
  }

  @Test("RAM at or above 7.5 GiB is ample and recommends five minutes")
  func ampleMemoryTierAndBoundary() {
    let exactFloor = DeviceCapabilityAdvisor.evaluate(
      ramBytes: DeviceCapabilityAdvisor.ampleMemoryFloorBytes,
      freeDiskBytes: 20_000_000_000
    )
    #expect(exactFloor.memoryTier == .ample)
    #expect(exactFloor.recommendedUnloadPolicy == .fiveMinutes)
    #expect(!exactFloor.needsAttention)
    #expect(exactFloor.isRecommendedPolicy(.fiveMinutes))

    let eightGiB = DeviceCapabilityAdvisor.evaluate(
      ramBytes: 8 * Self.oneGiB,
      freeDiskBytes: 20_000_000_000
    )
    #expect(eightGiB.memoryTier == .ample)
    #expect(eightGiB.recommendedUnloadPolicy == .fiveMinutes)
  }

  @Test("free disk check classifies below 1.5 GB SI as tight and 1.5 GB+ as adequate")
  func freeDiskHeadroomBoundaries() {
    let tight = DeviceCapabilityAdvisor.evaluate(
      ramBytes: 8 * Self.oneGiB,
      freeDiskBytes: 800_000_000
    )
    #expect(tight.storageStatus == .tight)
    #expect(tight.hasTightStorage)
    #expect(tight.needsAttention)

    let justBelow = DeviceCapabilityAdvisor.evaluate(
      ramBytes: 6 * Self.oneGiB,
      freeDiskBytes: DeviceCapabilityAdvisor.minimumRecommendedFreeDiskBytes - 1
    )
    #expect(justBelow.storageStatus == .tight)
    #expect(justBelow.needsAttention)

    let exactThreshold = DeviceCapabilityAdvisor.evaluate(
      ramBytes: 6 * Self.oneGiB,
      freeDiskBytes: DeviceCapabilityAdvisor.minimumRecommendedFreeDiskBytes
    )
    #expect(exactThreshold.storageStatus == .adequate)
    #expect(!exactThreshold.hasTightStorage)
    #expect(!exactThreshold.needsAttention)

    let zeroFree = DeviceCapabilityAdvisor.evaluate(
      ramBytes: 8 * Self.oneGiB,
      freeDiskBytes: 0
    )
    #expect(zeroFree.storageStatus == .tight)
    #expect(zeroFree.needsAttention)
  }

  @Test("missing or negative free disk value yields unknown without triggering false warning")
  func unknownDiskDoesNotTriggerFalseTightStorage() {
    let missing = DeviceCapabilityAdvisor.evaluate(
      ramBytes: 6 * Self.oneGiB,
      freeDiskBytes: nil
    )
    #expect(missing.freeDiskBytes == nil)
    #expect(missing.storageStatus == .unknown)
    #expect(!missing.hasTightStorage)
    #expect(!missing.needsAttention)

    let negative = DeviceCapabilityAdvisor.evaluate(
      ramBytes: 6 * Self.oneGiB,
      freeDiskBytes: -100
    )
    #expect(negative.freeDiskBytes == nil)
    #expect(negative.storageStatus == .unknown)
    #expect(!negative.hasTightStorage)
  }

  @Test("recorded keyboard snapshots are sanitized and never alter unload recommendation")
  func recordedKeyboardMemorySnapshots() {
    let withSnapshots = DeviceCapabilityAdvisor.evaluate(
      ramBytes: 6 * Self.oneGiB,
      freeDiskBytes: 4_000_000_000,
      recordedKeyboardLimitMB: 62,
      recordedKeyboardPeakMB: 31
    )
    #expect(withSnapshots.recordedKeyboardLimitMB == 62)
    #expect(withSnapshots.recordedKeyboardPeakMB == 31)
    #expect(withSnapshots.memoryTier == .standard)
    #expect(withSnapshots.recommendedUnloadPolicy == .oneMinute)

    let withZeroOrNegative = DeviceCapabilityAdvisor.evaluate(
      ramBytes: 8 * Self.oneGiB,
      freeDiskBytes: 4_000_000_000,
      recordedKeyboardLimitMB: 0,
      recordedKeyboardPeakMB: -5
    )
    #expect(withZeroOrNegative.recordedKeyboardLimitMB == nil)
    #expect(withZeroOrNegative.recordedKeyboardPeakMB == nil)
    #expect(withZeroOrNegative.recommendedUnloadPolicy == .fiveMinutes)
  }
}
