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

  init() {
    let initialRAM = Self.resolveRAMBytes()
    let initialDisk = Self.resolveSimulatorDiskOverride()
    let keyboardMemory = Self.readRecordedKeyboardMemory()
    let initialAssessment = DeviceCapabilityAdvisor.evaluate(
      ramBytes: initialRAM,
      freeDiskBytes: initialDisk,
      recordedKeyboardLimitMB: keyboardMemory.limitMB,
      recordedKeyboardPeakMB: keyboardMemory.peakMB
    )
    let savedPolicy = ModelUnloadPolicyStore(appGroup: appGroup)?.read().policy ?? .oneMinute
    _assessment = State(initialValue: initialAssessment)
    _currentPolicy = State(initialValue: savedPolicy)
  }

  private var showsMemoryRecommendation: Bool {
    assessment.isConstrainedMemory && currentPolicy != assessment.recommendedUnloadPolicy
  }

  private var showsActionableCard: Bool {
    showsMemoryRecommendation || assessment.hasTightStorage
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
    .task { await refresh() }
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
        Text("Memory policy matches this iPhone")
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
          } else if didApplyRecommendation, assessment.isConstrainedMemory {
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
    let ramBytes = Self.resolveRAMBytes()
    let keyboardMemory = Self.readRecordedKeyboardMemory()
    let simulatorDisk = Self.resolveSimulatorDiskOverride()
    let freeDiskBytes: Int64?
    if let simulatorDisk {
      freeDiskBytes = simulatorDisk
    } else {
      freeDiskBytes = await Task.detached(priority: .utility) {
        Self.readDeviceFreeDiskBytes()
      }.value
    }

    let nextAssessment = DeviceCapabilityAdvisor.evaluate(
      ramBytes: ramBytes,
      freeDiskBytes: freeDiskBytes,
      recordedKeyboardLimitMB: keyboardMemory.limitMB,
      recordedKeyboardPeakMB: keyboardMemory.peakMB
    )
    let savedPolicy = ModelUnloadPolicyStore(appGroup: appGroup)?.read().policy ?? .oneMinute
    guard !Task.isCancelled else { return }
    withAnimation(reducesMotion ? nil : .snappy) {
      assessment = nextAssessment
      currentPolicy = savedPolicy
      if !nextAssessment.isConstrainedMemory {
        didApplyRecommendation = false
      }
    }
  }

  private static func resolveRAMBytes() -> Int64 {
    #if targetEnvironment(simulator)
      if UserDefaults.standard.object(forKey: "simulatorRAMGB") != nil {
        let gb = UserDefaults.standard.double(forKey: "simulatorRAMGB")
        if gb > 0 {
          return Int64((gb * Double(1 << 30)).rounded())
        }
      }
    #endif
    return Int64(clamping: ProcessInfo.processInfo.physicalMemory)
  }

  private static func resolveSimulatorDiskOverride() -> Int64? {
    #if targetEnvironment(simulator)
      if UserDefaults.standard.object(forKey: "simulatorDiskFreeMB") != nil {
        let mb = UserDefaults.standard.double(forKey: "simulatorDiskFreeMB")
        return max(0, Int64((mb * 1_000_000).rounded()))
      }
    #endif
    return nil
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
