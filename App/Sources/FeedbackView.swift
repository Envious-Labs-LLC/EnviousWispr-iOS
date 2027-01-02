import EnviousWisprCore
import SwiftUI
import UIKit

/// Structured in-app feedback composer with optional non-PII setup info preview.
struct FeedbackView: View {
  @Environment(\.openURL) private var openURL
  @Environment(\.dynamicTypeSize) private var textSize

  private let destination: FeedbackDestination?
  private let outbox: FeedbackOutbox?

  @State private var category: FeedbackCategory = .bug
  @State private var message = ""
  @State private var replyEmail = ""
  @State private var includeDiagnostics = true
  @State private var diagnosticsSummary: String?
  @State private var isLoadingDiagnostics = false
  @State private var hasLoadedDraft = false

  @State private var validationProblem: String?
  @State private var deliveryStatus: String?
  @State private var didCopy = false
  @State private var isSending = false
  @State private var draftCoordinator: DraftCoordinator

  @FocusState private var focusedField: Field?

  private enum Field {
    case message
    case email
  }

  #if targetEnvironment(simulator)
    private static let resetDraftIfAsked: Void = {
      if UserDefaults.standard.bool(forKey: "simulatorResetFeedbackDraft") {
        try? FeedbackOutbox.appPrivate()?.clearDraft()
      }
    }()
  #endif

  init(
    destination: FeedbackDestination? = FeedbackDestination.configured,
    outbox: FeedbackOutbox? = FeedbackOutbox.appPrivate()
  ) {
    #if targetEnvironment(simulator)
      _ = Self.resetDraftIfAsked
    #endif
    self.destination = destination
    self.outbox = outbox
    _draftCoordinator = State(initialValue: DraftCoordinator(outbox: outbox))
  }

  private var graphemeCount: Int {
    FeedbackValidation.graphemeCount(message)
  }

  private var liveAPIKeyWarning: String? {
    if FeedbackValidation.detectBlockedAPIKeyPrefix(in: message) != nil
      || FeedbackValidation.detectBlockedAPIKeyPrefix(in: replyEmail) != nil
    {
      return String(localized: "Remove API keys before sharing feedback.")
    }
    return nil
  }

  private var activeWarning: String? {
    if let liveAPIKeyWarning {
      return liveAPIKeyWarning
    }
    if graphemeCount > FeedbackValidation.maxMessageGraphemes {
      return String(
        localized:
          "Message is too long (\(graphemeCount) of \(FeedbackValidation.maxMessageGraphemes) characters)."
      )
    }
    return validationProblem
  }

  private var canSubmit: Bool {
    !isSending
      && graphemeCount > 0
      && graphemeCount <= FeedbackValidation.maxMessageGraphemes
      && liveAPIKeyWarning == nil
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        categoryCard
        messageCard
        replyEmailCard
        diagnosticsCard

        if let activeWarning {
          Card {
            Text(activeWarning)
              .font(.subheadline)
              .foregroundStyle(Color(Palette.problem))
              .fixedSize(horizontal: false, vertical: true)
          }
          .accessibilityIdentifier("feedback.warning")
        }

        if let deliveryStatus {
          Card {
            Text(deliveryStatus)
              .font(.subheadline)
              .foregroundStyle(Color(Palette.on))
              .fixedSize(horizontal: false, vertical: true)
          }
          .accessibilityIdentifier("feedback.status")
        }

        actionsSection
      }
      .screenScrollPadding()
    }
    .scrollDismissesKeyboard(.interactively)
    .background(Wall())
    .foregroundStyle(Color(Palette.text))
    .navigationTitle("Send feedback")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if !message.isEmpty || !replyEmail.isEmpty {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Clear") {
            clearComposer()
          }
          .accessibilityIdentifier("feedback.clear")
        }
      }
    }
    .announcing(activeWarning ?? deliveryStatus)
    .task {
      await loadDraftIfNeeded()
      if includeDiagnostics {
        await loadDiagnosticsIfNeeded()
      }
    }
    .task(id: didCopy) {
      guard didCopy else { return }
      try? await Task.sleep(for: .seconds(2))
      if !Task.isCancelled { didCopy = false }
    }
    .onChange(of: category) { _, _ in scheduleDraftSave() }
    .onChange(of: message) { _, _ in
      validationProblem = nil
      deliveryStatus = nil
      scheduleDraftSave()
    }
    .onChange(of: replyEmail) { _, _ in
      validationProblem = nil
      deliveryStatus = nil
      scheduleDraftSave()
    }
    .onChange(of: includeDiagnostics) { _, enabled in
      scheduleDraftSave()
      if enabled {
        Task { await loadDiagnosticsIfNeeded() }
      }
    }
    .onDisappear {
      persistDraftNow()
    }
  }

  // MARK: - Sections

  private var categoryCard: some View {
    Card(spacing: 10) {
      Text("Topic")
        .font(.headline)
        .accessibilityAddTraits(.isHeader)
      if textSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 8) {
          ForEach(FeedbackCategory.allCases) { item in
            categoryButton(for: item)
          }
        }
      } else {
        Picker("Topic", selection: $category) {
          ForEach(FeedbackCategory.allCases) { item in
            Text(item.displayTitle).tag(item)
          }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("feedback.category")
      }
    }
  }

  private func categoryButton(for item: FeedbackCategory) -> some View {
    let selected = category == item
    return Button {
      category = item
    } label: {
      HStack {
        Text(item.displayTitle)
          .font(.body.weight(selected ? .semibold : .regular))
          .foregroundStyle(Color(Palette.text))
          .multilineTextAlignment(.leading)
        Spacer(minLength: 8)
        ChoiceMark(isChosen: selected)
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
      .background(
        Color(selected ? Palette.tint : Palette.field),
        in: .rect(cornerRadius: 14, style: .continuous)
      )
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityIdentifier("feedback.category.\(item.rawValue)")
  }

  private var messageCard: some View {
    Card(spacing: 10) {
      HStack(alignment: .firstTextBaseline) {
        Text("Message")
          .font(.headline)
          .accessibilityAddTraits(.isHeader)
        Spacer(minLength: 8)
        Text("\(graphemeCount) / \(FeedbackValidation.maxMessageGraphemes)")
          .font(.footnote)
          .monospacedDigit()
          .foregroundStyle(
            Color(
              graphemeCount > FeedbackValidation.maxMessageGraphemes
                ? Palette.problem : Palette.secondaryText
            )
          )
      }

      ZStack(alignment: .topLeading) {
        if message.isEmpty {
          Text("Describe what happened or what you would like to see.")
            .font(.body)
            .foregroundStyle(Color(Palette.secondaryText).opacity(0.75))
            .padding(.horizontal, 14)
            .padding(.vertical, 16)
            .allowsHitTesting(false)
        }
        TextEditor(text: $message)
          .scrollContentBackground(.hidden)
          .frame(minHeight: 140)
          .padding(.horizontal, 10)
          .padding(.vertical, 8)
          .focused($focusedField, equals: .message)
          .accessibilityLabel("Message")
          .accessibilityIdentifier("feedback.message")
      }
      .background(Color(Palette.field), in: .rect(cornerRadius: 14, style: .continuous))
      .contentShape(.rect)
      .onTapGesture { focusedField = .message }

      Text("Only what you write here is included. Dictated text, audio, and keys are never read.")
        .font(.footnote)
        .foregroundStyle(Color(Palette.secondaryText))
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var replyEmailCard: some View {
    Card(spacing: 8) {
      Text("Reply email (optional)")
        .font(.headline)
        .accessibilityAddTraits(.isHeader)
      TextField(
        "you@example.com",
        text: $replyEmail,
        prompt: Text("you@example.com")
          .foregroundStyle(Color(Palette.secondaryText).opacity(0.7))
      )
      .keyboardType(.emailAddress)
      .textContentType(.emailAddress)
      .textInputAutocapitalization(.never)
      .autocorrectionDisabled()
      .submitLabel(.done)
      .focused($focusedField, equals: .email)
      .padding(.horizontal, 14)
      .frame(minHeight: 44)
      .background(Color(Palette.field), in: .rect(cornerRadius: 14, style: .continuous))
      .accessibilityLabel("Reply email")
      .accessibilityIdentifier("feedback.email")
    }
  }

  private var diagnosticsCard: some View {
    Card(spacing: 10) {
      let words = VStack(alignment: .leading, spacing: 4) {
        Text("Include setup info")
          .font(.headline)
        Text("App version, iPhone model, iOS version, and setup status only.")
          .font(.footnote)
          .foregroundStyle(Color(Palette.secondaryText))
          .fixedSize(horizontal: false, vertical: true)
      }
      let toggle = Toggle(isOn: $includeDiagnostics) { words }
        .tint(Color(Palette.on))
        .frame(minHeight: 44)
        .accessibilityIdentifier("feedback.includeDiagnostics")

      if textSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 8) {
          words.accessibilityHidden(true)
          toggle.labelsHidden()
        }
      } else {
        toggle
      }

      if includeDiagnostics {
        VStack(alignment: .leading, spacing: 6) {
          Text("Included setup info")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color(Palette.secondaryText))
          if let diagnosticsSummary {
            Text(verbatim: diagnosticsSummary)
              .font(.footnote.monospaced())
              .foregroundStyle(Color(Palette.text))
              .fixedSize(horizontal: false, vertical: true)
              .textSelection(.enabled)
              .accessibilityIdentifier("feedback.diagnosticsPreview")
          } else if isLoadingDiagnostics {
            HStack(spacing: 8) {
              ProgressView().controlSize(.small)
              Text("Preparing setup info...")
                .font(.footnote)
                .foregroundStyle(Color(Palette.secondaryText))
            }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(Palette.field), in: .rect(cornerRadius: 14, style: .continuous))
      }
    }
  }

  @ViewBuilder private var actionsSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      if destination != nil {
        Button {
          Task { await sendDirectly() }
        } label: {
          if isSending {
            ProgressView().tint(Color(Palette.onButton))
          } else {
            Text("Send feedback")
          }
        }
        .buttonStyle(.main)
        .disabled(!canSubmit)
        .accessibilityIdentifier("feedback.send")
      } else {
        Button {
          emailFeedback()
        } label: {
          Text("Email feedback")
        }
        .buttonStyle(.main)
        .disabled(!canSubmit)
        .accessibilityIdentifier("feedback.emailButton")
      }

      Button {
        copyFormattedMessage()
      } label: {
        Text(didCopy ? "Copied" : "Copy message")
      }
      .buttonStyle(.second)
      .disabled(!canSubmit)
      .accessibilityIdentifier("feedback.copy")

      if destination == nil {
        Text(
          "Opens Mail addressed to \(FeedbackDestination.defaultSupportEmail), or copy your message to send another way."
        )
        .font(.footnote)
        .foregroundStyle(Color(Palette.secondaryText))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 6)
      }
    }
  }

  // MARK: - Actions & Persistence

  private func validatePayload() -> FeedbackSubmissionPayload? {
    let summary = includeDiagnostics ? diagnosticsSummary : nil
    switch FeedbackValidation.validate(
      category: category,
      message: message,
      replyEmail: replyEmail,
      diagnosticsSummary: summary
    ) {
    case .success(let payload):
      validationProblem = nil
      return payload
    case .failure(let error):
      switch error {
      case .emptyMessage:
        validationProblem = String(localized: "Write a message before sending.")
      case .messageTooLong(let count, let limit):
        validationProblem = String(
          localized: "Message is too long (\(count) of \(limit) characters)."
        )
      case .containsPossibleAPIKey:
        validationProblem = String(localized: "Remove API keys before sharing feedback.")
      case .invalidEmail:
        validationProblem = String(localized: "Enter a valid reply email, or leave it blank.")
      }
      return nil
    }
  }

  private func emailFeedback() {
    focusedField = nil
    guard let payload = validatePayload() else { return }
    guard let url = payload.mailtoURL() else {
      validationProblem = String(localized: "Could not open Mail. Copy your message instead.")
      return
    }
    openURL(url) { accepted in
      guard !accepted else { return }
      Task { @MainActor in
        validationProblem = String(localized: "Could not open Mail. Copy your message instead.")
      }
    }
  }

  private func copyFormattedMessage() {
    focusedField = nil
    guard let payload = validatePayload() else { return }
    UIPasteboard.general.string = payload.formattedText
    didCopy = true
    deliveryStatus = String(localized: "Message copied to clipboard.")
  }

  private func sendDirectly() async {
    focusedField = nil
    guard let destination, let payload = validatePayload() else { return }
    isSending = true
    defer { isSending = false }

    let sender = FeedbackSender()
    let outcome = await sender.send(payload, to: destination)
    switch outcome {
    case .delivered:
      resetFieldsAfterSend()
      deliveryStatus = String(localized: "Feedback sent. Thank you.")
    case .rejectedPermanent:
      validationProblem = String(
        localized: "Your feedback could not be accepted. Try emailing us instead."
      )
    case .retryableFailure:
      if let outbox {
        do {
          _ = try await Task.detached(priority: .utility) {
            try outbox.enqueue(payload)
          }.value
          resetFieldsAfterSend()
          deliveryStatus = String(
            localized: "Saved on this iPhone to send when a connection returns.")
        } catch {
          validationProblem = String(
            localized: "Could not send right now. Try emailing us or copying your message.")
        }
      } else {
        validationProblem = String(
          localized: "Could not send right now. Try emailing us or copying your message.")
      }
    }
  }

  private func resetFieldsAfterSend() {
    message = ""
    replyEmail = ""
    validationProblem = nil
    draftCoordinator.clearNow()
  }

  private func clearComposer() {
    focusedField = nil
    category = .bug
    message = ""
    replyEmail = ""
    validationProblem = nil
    deliveryStatus = nil
    didCopy = false
    draftCoordinator.clearNow()
  }

  private func loadDraftIfNeeded() async {
    guard !hasLoadedDraft else { return }
    let loaded = await draftCoordinator.load()
    if !hasLoadedDraft, message.isEmpty, replyEmail.isEmpty, let loaded {
      category = loaded.category
      message = loaded.message
      replyEmail = loaded.replyEmail
      includeDiagnostics = loaded.includeDiagnostics
    }
    hasLoadedDraft = true
  }

  private func loadDiagnosticsIfNeeded() async {
    guard diagnosticsSummary == nil, !isLoadingDiagnostics else { return }
    isLoadingDiagnostics = true
    defer { isLoadingDiagnostics = false }
    let info = await SupportDiagnosticsCollector.collect()
    diagnosticsSummary = info.formattedSummary
  }

  private func currentDraftSnapshot() -> FeedbackDraft {
    FeedbackDraft(
      category: category,
      message: message,
      replyEmail: replyEmail,
      includeDiagnostics: includeDiagnostics
    )
  }

  private func scheduleDraftSave() {
    guard hasLoadedDraft else { return }
    draftCoordinator.schedule(currentDraftSnapshot())
  }

  private func persistDraftNow() {
    guard hasLoadedDraft else { return }
    draftCoordinator.persistNow(currentDraftSnapshot())
  }
}

@MainActor
private final class DraftCoordinator {
  private let outbox: FeedbackOutbox?
  private var debounceTask: Task<Void, Never>?
  private var tailTask: Task<Void, Never>?

  init(outbox: FeedbackOutbox?) {
    self.outbox = outbox
  }

  func load() async -> FeedbackDraft? {
    let outbox = self.outbox
    return await Task.detached(priority: .userInitiated) {
      try? outbox?.loadDraft()
    }.value
  }

  func schedule(_ draft: FeedbackDraft) {
    debounceTask?.cancel()
    debounceTask = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(250))
      guard !Task.isCancelled, let self else { return }
      self.enqueue { outbox in
        Self.persist(draft, in: outbox)
      }
    }
  }

  func persistNow(_ draft: FeedbackDraft) {
    debounceTask?.cancel()
    debounceTask = nil
    enqueue { outbox in
      Self.persist(draft, in: outbox)
    }
  }

  func clearNow() {
    debounceTask?.cancel()
    debounceTask = nil
    enqueue { outbox in
      try? outbox?.clearDraft()
    }
  }

  private func enqueue(_ operation: @escaping @Sendable (FeedbackOutbox?) -> Void) {
    let previous = tailTask
    let outbox = self.outbox
    tailTask = Task.detached(priority: .utility) {
      await previous?.value
      operation(outbox)
    }
  }

  private nonisolated static func persist(_ draft: FeedbackDraft, in outbox: FeedbackOutbox?) {
    guard let outbox else { return }
    if draft.isEmpty && draft.category == .bug && draft.includeDiagnostics {
      try? outbox.clearDraft()
    } else {
      try? outbox.saveDraft(draft)
    }
  }
}

#Preview {
  NavigationStack {
    FeedbackView()
  }
}
