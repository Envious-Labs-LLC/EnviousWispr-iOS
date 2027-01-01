@preconcurrency import ContactsUI
import EnviousWisprCore
import SwiftUI
import UIKit

/// Presents iOS's system contact picker with no address-book permission prompt, extracts
/// distinctive names from the contacts the person picks, and waits for the picker to dismiss
/// before opening the confirmation sheet.
@MainActor @Observable final class ContactsImportCoordinator {
  struct Preview: Identifiable, Equatable, Sendable {
    let id = UUID()
    let importPreview: CustomWordsTransfer.ImportPreview
  }

  var preview: Preview?
  private var activeCoordinator: Coordinator?

  func pickContacts(existing: [CustomWordRecord]) {
    guard activeCoordinator == nil, preview == nil else { return }

    #if targetEnvironment(simulator)
      if let fixture = UserDefaults.standard.string(forKey: "simulatorContactNames") {
        let records = Self.simulatorContacts(from: fixture)
        let extracted = ContactNameExtractor.extractWords(from: records, existing: existing)
        preview = Preview(importPreview: extracted)
        return
      }
    #endif

    guard let presenter = Self.topMostViewController(),
      !presenter.isBeingPresented,
      !presenter.isBeingDismissed
    else {
      return
    }

    let picker = CNContactPickerViewController()
    let coordinator = Coordinator { [weak self] records in
      guard let self else { return }
      self.activeCoordinator = nil
      guard let records else { return }
      let extracted = ContactNameExtractor.extractWords(from: records, existing: existing)
      self.preview = Preview(importPreview: extracted)
    }
    activeCoordinator = coordinator
    picker.delegate = coordinator
    presenter.present(picker, animated: true)
  }

  private static func topMostViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let foregroundScenes = scenes.filter { $0.activationState == .foregroundActive }
    let candidateScenes = foregroundScenes.isEmpty ? scenes : foregroundScenes
    let windows = candidateScenes.flatMap(\.windows)
    let keyWindow = windows.first(where: \.isKeyWindow) ?? windows.first
    guard var current = keyWindow?.rootViewController else { return nil }
    while let presented = current.presentedViewController, !presented.isBeingDismissed {
      current = presented
    }
    return current
  }

  #if targetEnvironment(simulator)
    private static func simulatorContacts(from raw: String) -> [ContactNameRecord] {
      let separatorCharacters =
        raw.contains(";") || raw.contains("\n")
        ? CharacterSet(charactersIn: ";\n\r")
        : CharacterSet(charactersIn: ",")
      return raw.components(separatedBy: separatorCharacters).compactMap { entry in
        let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("|") {
          let parts = trimmed.components(separatedBy: "|").map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
          }
          return ContactNameRecord(
            givenName: parts.first ?? "",
            familyName: parts.count > 1 ? parts[1] : "",
            nickname: parts.count > 2 ? parts[2] : ""
          )
        }
        return ContactNameRecord(givenName: trimmed)
      }
    }
  #endif

  @MainActor private final class Coordinator: NSObject, @preconcurrency CNContactPickerDelegate {
    private let onFinish: @MainActor ([ContactNameRecord]?) -> Void
    private var hasFinished = false

    init(onFinish: @escaping @MainActor ([ContactNameRecord]?) -> Void) {
      self.onFinish = onFinish
      super.init()
    }

    func contactPicker(_ picker: CNContactPickerViewController, didSelect contacts: [CNContact]) {
      let records = contacts.map {
        ContactNameRecord(
          givenName: $0.givenName,
          familyName: $0.familyName,
          nickname: $0.nickname
        )
      }
      finish(picker: picker, records: records)
    }

    func contactPickerDidCancel(_ picker: CNContactPickerViewController) {
      finish(picker: picker, records: nil)
    }

    private func finish(
      picker: CNContactPickerViewController,
      records: [ContactNameRecord]?
    ) {
      guard !hasFinished else { return }
      hasFinished = true
      Task { @MainActor in
        await waitForDismissal(of: picker)
        onFinish(records)
      }
    }

    private func waitForDismissal(of picker: CNContactPickerViewController) async {
      if picker.presentingViewController == nil { return }
      if let transition = picker.transitionCoordinator {
        await withCheckedContinuation { continuation in
          transition.animate(alongsideTransition: nil) { _ in
            continuation.resume()
          }
        }
      }
      if picker.presentingViewController != nil && !picker.isBeingDismissed {
        await withCheckedContinuation { continuation in
          picker.dismiss(animated: true) {
            continuation.resume()
          }
        }
      }
      for _ in 0..<80 where picker.presentingViewController != nil {
        try? await Task.sleep(for: .milliseconds(25))
      }
    }
  }
}

/// Preview sheet shown after picking contacts, disclosing how many names will be added before
/// writing them to the dictionary.
struct ContactsPickerSheet: View {
  let preview: ContactsImportCoordinator.Preview
  let onImport: ([CustomWordsTransferEntry]) -> (result: CustomWordsImportResult?, problem: String?)
  let onImported: (String) -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var problem: String?

  private var toAdd: [CustomWordsTransferEntry] {
    preview.importPreview.toAdd
  }

  private var duplicatesWithExisting: Int {
    preview.importPreview.duplicatesWithExisting
  }

  private var confirmButtonTitle: String {
    toAdd.count == 1
      ? String(localized: "Add 1 name")
      : String(localized: "Add \(toAdd.count) names")
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        Text("Import from contacts")
          .font(.headline(22, like: .title2))
          .accessibilityAddTraits(.isHeader)
          .padding(.horizontal, 6)

        Card(spacing: 8) {
          Text(summaryHeadline)
            .font(.headline)
            .accessibilityIdentifier("contacts import count")
          if !toAdd.isEmpty, duplicatesWithExisting > 0 {
            Text("\(duplicatesWithExisting) already saved.")
              .font(.subheadline)
              .foregroundStyle(Color(Palette.secondaryText))
          }
          Text("Adds names to your dictionary.")
            .font(.subheadline)
            .foregroundStyle(Color(Palette.secondaryText))
        }

        if !toAdd.isEmpty {
          Card(spacing: 10) {
            LazyVStack(alignment: .leading, spacing: 10) {
              ForEach(Array(toAdd.enumerated()), id: \.element.word) { index, entry in
                if index > 0 {
                  Divider().overlay(Color(Palette.line))
                }
                Text(verbatim: entry.word)
                  .font(.body)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
          }
          .accessibilityIdentifier("contacts import preview list")
        }

        if let problem {
          Text(problem)
            .font(.subheadline)
            .foregroundStyle(Color(Palette.problem))
            .padding(.horizontal, 6)
        }

        if toAdd.isEmpty {
          Button("Done") {
            dismiss()
          }
          .buttonStyle(.main)
          .padding(.top, 4)
        } else {
          ButtonPair {
            Button("Cancel") {
              dismiss()
            }
            .buttonStyle(.second)
          } main: {
            Button(confirmButtonTitle, action: performImport)
              .buttonStyle(.main)
              .accessibilityIdentifier("contacts import confirm")
          }
          .padding(.top, 4)
        }
      }
      .padding(20)
    }
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationBarTitleDisplayMode(.inline)
    .announcing(problem)
  }

  private var summaryHeadline: String {
    if toAdd.isEmpty {
      if duplicatesWithExisting > 0 {
        return String(localized: "All names already saved")
      }
      return String(localized: "No new names")
    }
    return toAdd.count == 1
      ? String(localized: "1 new name")
      : String(localized: "\(toAdd.count) new names")
  }

  private func performImport() {
    let outcome = onImport(toAdd)
    if let errorMessage = outcome.problem {
      problem = errorMessage
      return
    }
    onImported(
      WordList.importSummary(
        added: outcome.result?.added ?? 0,
        skipped: (outcome.result?.skippedExisting ?? 0) + duplicatesWithExisting
      )
    )
    dismiss()
  }
}
