import EnviousWisprCore
import SwiftUI
import UIKit

/// Opt-in sheet for keeping distinctive names from Contacts synced to the on-device dictionary.
struct ContactsSyncSheet: View {
  var coordinator: ContactsLaunchSyncCoordinator
  var onChanged: () -> Void = {}

  @Environment(\.dynamicTypeSize) private var textSize
  @Environment(\.openURL) private var openURL
  @Environment(\.scenePhase) private var scenePhase

  @State private var isConfirmingRemove = false

  private var toggleBinding: Binding<Bool> {
    Binding(
      get: { coordinator.isEnabled && !coordinator.authorization.isBlocked },
      set: { next in
        Task {
          await coordinator.setEnabled(next)
          onChanged()
        }
      }
    )
  }

  private var syncedCountText: String {
    coordinator.syncedWordCount == 1
      ? String(localized: "1 synced name")
      : String(localized: "\(coordinator.syncedWordCount) synced names")
  }

  private var removeAlertTitle: String {
    coordinator.syncedWordCount == 1
      ? String(localized: "Remove 1 synced name and turn off sync?")
      : String(localized: "Remove \(coordinator.syncedWordCount) synced names and turn off sync?")
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        Text("Contacts sync")
          .font(.headline(22, like: .title2))
          .accessibilityAddTraits(.isHeader)
          .padding(.horizontal, 6)

        toggleCard

        if coordinator.authorization.isBlocked {
          permissionCard
        }

        if let problem = coordinator.problem {
          Card(spacing: 6) {
            Text(problem)
              .font(.subheadline)
              .foregroundStyle(Color(Palette.problem))
              .fixedSize(horizontal: false, vertical: true)
          }
        }

        if coordinator.syncedWordCount > 0 {
          removeCard
        }
      }
      .screenScrollPadding()
    }
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationBarTitleDisplayMode(.inline)
    .announcing(coordinator.problem)
    .onAppear {
      coordinator.refresh()
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active {
        coordinator.refresh()
      }
    }
    .alert(
      removeAlertTitle,
      isPresented: $isConfirmingRemove
    ) {
      Button("Remove", role: .destructive) {
        Task {
          if await coordinator.removeSyncedNames() {
            onChanged()
          }
        }
      }
      Button("Cancel", role: .cancel) {}
    }
    .closesForDictation($isConfirmingRemove)
  }

  private var toggleCard: some View {
    Card(spacing: 10) {
      Toggle(isOn: toggleBinding) {
        HStack(spacing: CardSymbol.gap) {
          if CardSymbol.inset(in: textSize) > 0 {
            CardSymbol(name: "person.crop.circle.badge.checkmark")
          }
          Text("Keep contacts in sync")
            .font(.headline)
            .foregroundStyle(Color(Palette.text))
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .tint(Color(Palette.on))
      .disabled(coordinator.isSyncing)
      .frame(minHeight: 44)
      .accessibilityIdentifier("contactsSync.toggle")

      Text("Checks for new contacts when EnviousWispr opens. Names stay on this iPhone.")
        .font(.subheadline)
        .foregroundStyle(Color(Palette.secondaryText))
        .fixedSize(horizontal: false, vertical: true)

      if coordinator.syncedWordCount > 0 {
        Divider().overlay(Color(Palette.line))
        Text(syncedCountText)
          .font(.footnote.weight(.medium))
          .foregroundStyle(Color(Palette.secondaryText))
          .accessibilityIdentifier("contactsSync.count")
      }
    }
  }

  private var permissionCard: some View {
    Card(spacing: 12) {
      HStack(spacing: CardSymbol.gap) {
        if CardSymbol.inset(in: textSize) > 0 {
          CardSymbol(name: "hand.raised.fill")
        }
        Text("Contacts access is off")
          .font(.headline)
          .foregroundStyle(Color(Palette.text))
          .fixedSize(horizontal: false, vertical: true)
      }
      .accessibilityIdentifier("contactsSync.accessOff")

      Button("Open Settings") {
        if let url = URL(string: UIApplication.openSettingsURLString) {
          openURL(url)
        }
      }
      .buttonStyle(.main)
      .accessibilityIdentifier("contactsSync.openSettings")
    }
  }

  private var removeCard: some View {
    Card(spacing: 0) {
      Button(role: .destructive) {
        isConfirmingRemove = true
      } label: {
        Text("Remove synced names")
          .font(.headline)
          .foregroundStyle(Color(Palette.problem))
          .frame(maxWidth: .infinity, minHeight: 44, alignment: .center)
          .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .disabled(coordinator.isSyncing)
      .accessibilityIdentifier("contactsSync.removeButton")
    }
  }
}

#Preview {
  ClosableSheet {
    ContactsSyncSheet(coordinator: ContactsLaunchSyncCoordinator.shared)
  }
}
