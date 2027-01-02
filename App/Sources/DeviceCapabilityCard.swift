import EnviousWisprCore
import EnviousWisprModels
import Foundation
import SwiftUI

/// Advisory card showing whether this iPhone's memory policy and free storage fit local speech
/// and EG-1 comfortably. Quiet single-line summary on standard/ample devices with enough space;
/// actionable guidance only when memory is constrained or free storage is below 1.5 GB.
struct DeviceCapabilityCard: View {
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.accessibilityReduceMotion) private var reducesMotion

  @State private var assessment: DeviceCapabilityAssessment
  @State private var currentPolicy: ModelUnloadPolicy
  @State private var didApplyRecommendation = false
  @State private var saveProblem: String?

  private struct Snapshot {
    let assessment: DeviceCapabilityAssessment
    let policy: ModelUnloadPolicy
  }

  init() {
    let initial = Self.makeSnapshot(freeDiskBytes: nil)
    _assessment = State(initialValue: initial.assessment)
    _currentPolicy = State(initialValue: initial.policy)
  }

  private var showsMemoryRecommendation: Bool {
    assessment.isConstrainedMemory && currentPolicy != assessment.recommendedUnloadPolicy
  }

  private var showsAppliedConfirmation: Bool {
    didApplyRecommendation && assessment.isConstrainedMemory
      && currentPolicy == assessment.recommendedUnloadPolicy
  }

  private var showsActionableCard: Bool {
    showsMemoryRecommendation || showsAppliedConfirmation || assessment.hasTightStorage
  }

  var body: some View {
    Group {
      if showsActionableCard {
        actionableCard
      } else {
        quietSummaryCard
      }
    }
    .announcing(saveProblem)
    .onAppear { Task { await refresh() } }
    .onChange(of: scenePhase) { _, phase in
      guard phase == .active else { return }
      Task { await refresh() }
    }
  }

  private var quietSummaryCard: some View {
    Card(spacing: 8) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Image(systemName: "checkmark.circle.fill")
          .foregroundStyle(Color(Palette.on))
          .accessibilityHidden(true)
        Text("No memory policy change needed")
          .font(.subheadline)
          .foregroundStyle(Color(Palette.secondaryText))
          .fixedSize(horizontal: false, vertical: true)
      }
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("setup.capability.summary")
    }
  }

  private var actionableCard: some View {
    Card(spacing: 12) {
      HStack(alignment: .top, spacing: CardSymbol.gap) {
        if CardSymbol.inset(in: textSize) > 0 {
          CardSymbol(
            name: assessment.hasTightStorage
              ? "externaldrive.badge.exclamationmark" : "memorychip")
        }
        VStack(alignment: .leading, spacing: 6) {
          Text("Memory and storage")
            .font(.headline)
            .foregroundStyle(Color(Palette.text))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)

          if showsMemoryRecommendation {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
              Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(Color(Palette.accent))
                .accessibilityHidden(true)
              Text("Unload right away fits this iPhone's memory best.")
                .font(.subheadline)
                .foregroundStyle(Color(Palette.secondaryText))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("setup.capability.memoryAdvice")
            }
          } else if showsAppliedConfirmation {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
              Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color(Palette.on))
                .accessibilityHidden(true)
              Text("Memory policy set to Unload right away.")
                .font(.subheadline)
                .foregroundStyle(Color(Palette.secondaryText))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("setup.capability.applied")
            }
          }

          if assessment.hasTightStorage, let freeDiskBytes = assessment.freeDiskBytes {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
              Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color(Palette.problem))
                .accessibilityHidden(true)
              Text(
                "Only \(ModelDownload.size(freeDiskBytes)) free. Keep at least 1.5 GB free for speech and on-device polish."
              )
              .font(.subheadline)
              .foregroundStyle(Color(Palette.problem))
              .fixedSize(horizontal: false, vertical: true)
              .accessibilityIdentifier("setup.capability.storageWarning")
            }
          }

          if let saveProblem {
            Text(saveProblem)
              .font(.footnote)
              .foregroundStyle(Color(Palette.problem))
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }

      if showsMemoryRecommendation {
        Button {
          applyRecommendedPolicy()
        } label: {
          Text("Apply recommended")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color(Palette.onButton))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .background(Color(Palette.button), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("setup.capability.apply")
      }
    }
  }

  private func applyRecommendedPolicy() {
    let target = assessment.recommendedUnloadPolicy
    do {
      guard let store = ModelUnloadPolicyStore(appGroup: appGroup) else {
        throw CocoaError(.fileNoSuchFile)
      }
      try store.write(ModelUnloadPolicySettings(policy: target))
      saveProblem = nil
      withAnimation(reducesMotion ? nil : .snappy) {
        currentPolicy = target
        didApplyRecommendation = true
      }
      OnDevicePolish.refreshIdlePolicy()
      UIAccessibility.announce(String(localized: "Memory policy set to Unload right away."))
    } catch {
      saveProblem = String(localized: "Could not save. Try again.")
    }
  }

  private func refresh() async {
    let deviceDisk: Int64?
    if Self.resolveSimulatorDiskOverride() != nil {
      deviceDisk = nil
    } else {
      deviceDisk = await Task.detached(priority: .utility) {
        Self.readDeviceFreeDiskBytes()
      }.value
    }

    let next = Self.makeSnapshot(freeDiskBytes: deviceDisk)
    guard !Task.isCancelled else { return }
    withAnimation(reducesMotion ? nil : .snappy) {
      assessment = next.assessment
      currentPolicy = next.policy
      if !next.assessment.isConstrainedMemory
        || next.policy != next.assessment.recommendedUnloadPolicy
      {
        didApplyRecommendation = false
      }
    }
  }

  private static func makeSnapshot(freeDiskBytes: Int64?) -> Snapshot {
    let ramBytes = resolveRAMBytes()
    let resolvedDisk = resolveSimulatorDiskOverride() ?? freeDiskBytes
    let keyboardMemory = readRecordedKeyboardMemory()
    let assessment = DeviceCapabilityAdvisor.evaluate(
      ramBytes: ramBytes,
      freeDiskBytes: resolvedDisk,
      recordedKeyboardLimitMB: keyboardMemory.limitMB,
      recordedKeyboardPeakMB: keyboardMemory.peakMB
    )
    let policy = ModelUnloadPolicyStore(appGroup: appGroup)?.read().policy ?? .oneMinute
    return Snapshot(assessment: assessment, policy: policy)
  }

  private static func resolveRAMBytes() -> Int64 {
    if let override = parseSimulatorByteOverride(
      key: "simulatorRAMGB", multiplier: Double(1 << 30))
    {
      return override
    }
    return Int64(clamping: ProcessInfo.processInfo.physicalMemory)
  }

  private static func resolveSimulatorDiskOverride() -> Int64? {
    parseSimulatorByteOverride(key: "simulatorDiskFreeMB", multiplier: 1_000_000)
  }

  private static func parseSimulatorByteOverride(key: String, multiplier: Double) -> Int64? {
    #if targetEnvironment(simulator)
      guard let raw = UserDefaults.standard.object(forKey: key) else { return nil }
      let value: Double?
      if let number = raw as? NSNumber {
        value = number.doubleValue
      } else if let text = raw as? String {
        value = Double(text.trimmingCharacters(in: .whitespacesAndNewlines))
      } else {
        value = nil
      }
      guard let value, value.isFinite else { return nil }
      if value <= 0 { return 0 }
      let scaled = (value * multiplier).rounded()
      if scaled >= Double(Int64.max) { return Int64.max }
      return Int64(scaled)
    #else
      return nil
    #endif
  }

  private static func readRecordedKeyboardMemory() -> (limitMB: Int?, peakMB: Int?) {
    guard let recorded = KeyboardMemory.recorded else { return (nil, nil) }
    let limitMB = recorded.limit > 0 ? (recorded.limit + (1 << 19)) >> 20 : nil
    let peakMB = recorded.mostInUse > 0 ? (recorded.mostInUse + (1 << 19)) >> 20 : nil
    return (limitMB, peakMB)
  }

  private nonisolated static func readDeviceFreeDiskBytes() -> Int64? {
    let key = URLResourceKey.volumeAvailableCapacityForImportantUsageKey
    return (try? URL.homeDirectory.resourceValues(forKeys: [key]))?
      .volumeAvailableCapacityForImportantUsage
  }
}

#Preview {
  ScrollView {
    DeviceCapabilityCard()
      .padding(16)
  }
  .background(Wall())
}
