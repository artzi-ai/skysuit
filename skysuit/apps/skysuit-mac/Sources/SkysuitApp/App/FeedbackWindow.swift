import AppKit
import UniformTypeIdentifiers

/// The one window behind "Send feedback…" and "Report a bug…": your email, a
/// text box, the facts the app attaches, Cancel / Send…. Send POSTs straight from the app to
/// `FeedbackClient.endpoint` — skysuit.artzi.ai — with no mail client in between
///. Send stays disabled until the email is an address and
/// something was typed.
///
/// Images: an OPT-IN screenshot checkbox (off by default — the app
/// captures the ENTIRE screen only when you tick it, and shows a preview of that same shot
/// in the form before Send) and an Attach Image… button; up to 3 images in total, the
/// screenshot counted among them. The image row is a dropzone: pictures
/// dragged from Finder or another app can be dropped on it — or anywhere on the dialog —
/// and land in the same attachment set.
final class FeedbackWindowController: NSObject, NSWindowDelegate, NSTextViewDelegate, NSTextFieldDelegate {
  static let width: CGFloat = 560
  static let height: CGFloat = 560
  /// Extra content height the window takes while the screenshot preview is shown.
  static let previewExtra: CGFloat = 124

  private let diagnostics: () -> FeedbackDiagnostics
  private let log: (String) -> Void
  /// where the local list of sent support requests lives 
  private let dataDir: URL?
  private var window: NSWindow?
  private var headingLabel: NSTextField?
  private var leadLabel: NSTextField?
  private var emailField: NSTextField?
  private var gateNote: NSTextField?
  private var textView: NSTextView?
  private var diagnosticsLabel: NSTextField?
  private var hintLabel: NSTextField?
  private var sendButton: NSButton?
  private var screenshotBox: NSButton?
  private var attachButton: NSButton?
  private var countLabel: NSTextField?
  private var thumbsStack: NSStackView?
  private var statusLabel: NSTextField?
  private var attachments = FeedbackAttachmentSet()
  private var capturingScreenshot = false
  private var kind: FeedbackKind = .feedback
  private var sending = false

  init(
    diagnostics: @escaping () -> FeedbackDiagnostics = { FeedbackDiagnostics.current() },
    log: @escaping (String) -> Void = { _ in },
    dataDir: URL? = nil
  ) {
    self.diagnostics = diagnostics
    self.log = log
    self.dataDir = dataDir
    super.init()
  }

  var isVisible: Bool { window?.isVisible ?? false }

  /// For tests: the attachment set the window currently holds.
  var attachedImages: [FeedbackImage] { attachments.images }

  func show(_ kind: FeedbackKind) {
    self.kind = kind
    if window == nil { build() }
    guard let window, let textView else { return }
    window.title = kind.windowTitle
    headingLabel?.stringValue = kind.windowTitle
    leadLabel?.stringValue = kind.lead
    diagnosticsLabel?.stringValue = "Attached: \(diagnostics().text.replacingOccurrences(of: "\n", with: " · "))"
    textView.string = ""
    emailField?.stringValue = ""
    hintLabel?.stringValue = Self.hint
    // a previous report's images never leak into the next one — the screenshot is opt-in every time
    attachments.reset()
    capturingScreenshot = false
    screenshotBox?.state = .off
    statusLabel?.stringValue = ""
    refreshImages()
    sending = false
    refreshSendButton()
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(emailField)
    log("feedback: \(kind.rawValue) window open")
  }

  /// The agent's half of the form: open the form with the message and email
  /// it filled in, so the user can review or change it before Send — nothing is sent yet.
  func prefill(_ kind: FeedbackKind, email: String, message: String) {
    show(kind)
    emailField?.stringValue = email
    textView?.string = message
    refreshSendButton()
    if let textView { window?.makeFirstResponder(textView) }
    log("feedback: prefilled \(kind.rawValue) form from the agent (\(message.count) chars)")
  }

  /// What the open form holds right now — what the agent's send-open mode sends.
  struct Draft {
    var kind: FeedbackKind
    var email: String
    var message: String
    var images: [FeedbackImage]
  }

  func currentDraft() -> Draft? {
    guard let window, window.isVisible, let emailField, let textView else { return nil }
    return Draft(kind: kind, email: emailField.stringValue, message: textView.string, images: attachments.images)
  }

  /// Close the form after the agent sent its draft (the user confirmed by voice).
  func closeAfterExternalSend() {
    hintLabel?.stringValue = "Sent — thank you."
    window?.close()
  }

  static let hint = "Sends directly to skysuit.artzi.ai — nothing opens in your email app."

  private func build() {
    let w = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.height),
      styleMask: [.titled, .closable, .resizable],
      backing: .buffered,
      defer: false)
    w.isReleasedWhenClosed = false
    w.delegate = self
    w.center()
    w.minSize = NSSize(width: 500, height: 480)

    let content = FeedbackDropView(frame: .zero)
    content.acceptsDrag = { [weak self] pb in (self?.attachments.canAdd ?? false) && FeedbackImageDrop.carriesImages(pb) }
    content.onDrop = { [weak self] pb in self?.acceptDroppedImages(pb) }
    w.contentView = content

    let heading = settingsHeading("Send feedback")
    heading.translatesAutoresizingMaskIntoConstraints = false
    headingLabel = heading

    let lead = settingsLead("")
    leadLabel = lead
    lead.maximumNumberOfLines = 3

    let emailLabel = NSTextField(labelWithString: "Your email (required)")
    emailLabel.translatesAutoresizingMaskIntoConstraints = false
    emailLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
    emailLabel.textColor = .secondaryLabelColor

    let email = NSTextField()
    email.translatesAutoresizingMaskIntoConstraints = false
    email.placeholderString = "you@example.com"
    email.font = NSFont.systemFont(ofSize: 13, weight: .regular)
    email.delegate = self
    emailField = email

    // the Send gate, said out loud: Send sits grey until the
    // email is an address and something was typed — name the missing half right here.
    let gate = settingsSmall("")
    gate.maximumNumberOfLines = 2
    gate.textColor = .systemOrange
    gate.isHidden = true
    gateNote = gate

    let emailRow = NSStackView(views: [emailLabel, email, gate])
    emailRow.translatesAutoresizingMaskIntoConstraints = false
    emailRow.orientation = .vertical
    emailRow.alignment = .leading
    emailRow.spacing = 4

    let scroll = NSScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.borderType = .bezelBorder

    let tv = FeedbackDropTextView()
    tv.acceptsImageDrag = { [weak self] pb in
      (self?.attachments.canAdd ?? false) && FeedbackImageDrop.carriesImages(pb)
    }
    tv.onImageDrop = { [weak self] pb in self?.acceptDroppedImages(pb) }
    tv.frame = NSRect(x: 0, y: 0, width: Self.width - 44, height: 150)
    tv.isEditable = true
    tv.isSelectable = true
    tv.isRichText = false
    tv.allowsUndo = true
    tv.drawsBackground = true
    tv.backgroundColor = .textBackgroundColor
    tv.textColor = .labelColor
    tv.insertionPointColor = .labelColor
    tv.font = NSFont.systemFont(ofSize: 13, weight: .regular)
    tv.textContainerInset = NSSize(width: 8, height: 8)
    tv.isVerticallyResizable = true
    tv.isHorizontallyResizable = false
    tv.autoresizingMask = [.width]
    tv.textContainer?.widthTracksTextView = true
    tv.delegate = self
    scroll.documentView = tv
    textView = tv

    // ── images: opt-in screenshot + up to 3 in total ──
    let shot = NSButton(
      checkboxWithTitle: "Include a screenshot of your entire screen (opt in)",
      target: self, action: #selector(screenshotToggled(_:)))
    shot.translatesAutoresizingMaskIntoConstraints = false
    shot.font = NSFont.systemFont(ofSize: 12, weight: .regular)
    shot.state = .off
    shot.toolTip = "Captures your whole screen right now and sends it with the report. Off unless you tick it."
    screenshotBox = shot

    let attach = ClosureButton.make("Attach Image…") { [weak self] in self?.attachTapped() }
    attach.toolTip = "Add a picture to the report (png, jpg, heic). Up to 3 images in total."
    attachButton = attach

    let count = settingsSmall(FeedbackImageRules.countLine(count: 0))
    count.maximumNumberOfLines = 1
    countLabel = count

    let controls = NSStackView(views: [attach, count])
    controls.translatesAutoresizingMaskIntoConstraints = false
    controls.orientation = .horizontal
    controls.alignment = .centerY
    controls.spacing = 10

    // the dropzone: a picture dragged onto the form lands here
    let dropHint = settingsSmall("Drop images here — or drag them anywhere onto this window.")
    dropHint.maximumNumberOfLines = 2
    let dropBody = NSStackView(views: [dropHint, controls])
    dropBody.translatesAutoresizingMaskIntoConstraints = false
    dropBody.orientation = .vertical
    dropBody.alignment = .leading
    dropBody.spacing = 4
    let drop = FeedbackDropView(frame: .zero)
    drop.translatesAutoresizingMaskIntoConstraints = false
    drop.acceptsDrag = { [weak self] pb in
      (self?.attachments.canAdd ?? false) && FeedbackImageDrop.carriesImages(pb)
    }
    drop.onDrop = { [weak self] pb in self?.acceptDroppedImages(pb) }
    drop.addSubview(dropBody)
    NSLayoutConstraint.activate([
      dropBody.leadingAnchor.constraint(equalTo: drop.leadingAnchor, constant: 10),
      dropBody.trailingAnchor.constraint(lessThanOrEqualTo: drop.trailingAnchor, constant: -10),
      dropBody.topAnchor.constraint(equalTo: drop.topAnchor, constant: 8),
      dropBody.bottomAnchor.constraint(equalTo: drop.bottomAnchor, constant: -8),
    ])

    let thumbs = NSStackView()
    thumbs.translatesAutoresizingMaskIntoConstraints = false
    thumbs.orientation = .horizontal
    thumbs.alignment = .centerY
    thumbs.spacing = 8
    thumbsStack = thumbs

    let status = settingsSmall("")
    status.maximumNumberOfLines = 2
    statusLabel = status

    let imageBlock = NSStackView(views: [shot, drop, thumbs, status])
    imageBlock.translatesAutoresizingMaskIntoConstraints = false
    imageBlock.orientation = .vertical
    imageBlock.alignment = .leading
    imageBlock.spacing = 6

    let attached = settingsSmall("")
    attached.maximumNumberOfLines = 2
    diagnosticsLabel = attached

    let hint = settingsSmall(Self.hint)
    hint.maximumNumberOfLines = 2
    hintLabel = hint

    let cancel = ClosureButton.make("Cancel") { [weak self] in self?.window?.close() }
    cancel.keyEquivalent = "\u{1b}"
    let send = ClosureButton.make("Send") { [weak self] in self?.sendTapped() }
    send.keyEquivalent = "\r"
    send.keyEquivalentModifierMask = [.command]
    send.toolTip = "Send the message to us (⌘↩)"
    send.isEnabled = false
    sendButton = send

    let spacer = NSView()
    spacer.translatesAutoresizingMaskIntoConstraints = false
    spacer.setContentHuggingPriority(NSLayoutConstraint.Priority(1), for: .horizontal)
    let footer = NSStackView(views: [spacer, cancel, send])
    footer.translatesAutoresizingMaskIntoConstraints = false
    footer.orientation = .horizontal
    footer.spacing = 8
    footer.alignment = .centerY

    let stack = NSStackView(views: [heading, lead, emailRow, scroll, imageBlock, attached, hint, footer])
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 10
    stack.setCustomSpacing(14, after: lead)
    content.addSubview(stack)

    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
      stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22),
      stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
      stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18),
      lead.widthAnchor.constraint(equalTo: stack.widthAnchor),
      emailRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
      email.widthAnchor.constraint(equalTo: emailRow.widthAnchor),
      scroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
      scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 120),
      imageBlock.widthAnchor.constraint(equalTo: stack.widthAnchor),
      drop.widthAnchor.constraint(equalTo: imageBlock.widthAnchor),
      attached.widthAnchor.constraint(equalTo: stack.widthAnchor),
      hint.widthAnchor.constraint(equalTo: stack.widthAnchor),
      footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
    ])

    window = w
  }

  // MARK: — images 

  @objc private func screenshotToggled(_ sender: NSButton) {
    if sender.state == .on {
      guard attachments.canAdd else {
        sender.state = .off
        NSSound.beep()
        return
      }
      beginScreenshotCapture(retake: false)
    } else {
      attachments.removeScreenshot()
      if (statusLabel?.stringValue ?? "").hasPrefix("Screenshot captured") { statusLabel?.stringValue = "" }
      refreshImages()
    }
  }

  /// Capture the whole screen now. A fresh tick adds the shot; a RETAKE 
  /// replaces the held screenshot in place — its preview stays up, attached files stay,
  /// and if the new capture fails the old screenshot is kept (status names the error).
  private func beginScreenshotCapture(retake: Bool) {
    guard !capturingScreenshot else { return }
    capturingScreenshot = true
    statusLabel?.stringValue = retake ? "Retaking screenshot…" : "Capturing screenshot…"
    log("feedback: \(retake ? "retaking" : "capturing") screenshot (entire screen)")
    refreshImages() // disables the retake button while the capture runs
    Task { [weak self] in
      let result = await FeedbackImagePrepare.captureScreenshot()
      await MainActor.run { [weak self] in
        guard let self else { return }
        self.capturingScreenshot = false
        switch result {
        case .captured(let image):
          let kept = retake ? self.attachments.replaceScreenshot(with: image) : self.attachments.add(image)
          if kept {
            self.statusLabel?.stringValue = "Screenshot captured — preview below. It goes with the report."
            self.log("feedback: screenshot \(retake ? "retaken" : "attached") (\(image.bytes) B)")
          } else if !retake {
            self.screenshotBox?.state = .off
          } else {
            self.statusLabel?.stringValue = "Could not replace the screenshot — the report carries at most \(FeedbackImageRules.maxCount) images."
          }
        case .failed(let message):
          if !retake { self.screenshotBox?.state = .off }
          self.statusLabel?.stringValue = message
          self.log("feedback: screenshot failed — \(message)")
        }
        self.refreshImages()
      }
    }
  }

  private func attachTapped() {
    guard attachments.canAdd else {
      NSSound.beep()
      return
    }
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = false
    panel.canChooseFiles = true
    panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
    panel.prompt = "Attach"
    panel.message = "Choose up to \(attachments.room) image\(attachments.room == 1 ? "" : "s") to send with the report"
    guard panel.runModal() == .OK else { return }
    var skipped = 0
    for url in panel.urls {
      guard attachments.canAdd else {
        skipped += 1
        continue
      }
      guard let data = try? Data(contentsOf: url),
        let image = FeedbackImagePrepare.image(from: data, name: url.lastPathComponent)
      else {
        skipped += 1
        continue
      }
      attachments.add(image)
      log("feedback: image attached \(image.name) (\(image.bytes) B)")
    }
    statusLabel?.stringValue =
      skipped > 0 ? "Skipped \(skipped) — a report carries at most \(FeedbackImageRules.maxCount) images." : ""
    refreshImages()
  }

  /// A picture was dropped on the dialog (or its dropzone box): every readable image file
  /// (or the one raw image dragged from another app) joins the attachment set, capped at
  /// three with the screenshot; non-images and extras past the cap are named in the status.
  private func acceptDroppedImages(_ pb: NSPasteboard) {
    guard attachments.canAdd else {
      NSSound.beep()
      statusLabel?.stringValue = "The report already carries \(FeedbackImageRules.maxCount) images."
      return
    }
    let dropped = FeedbackImageDrop.images(from: pb)
    var skipped = dropped.skipped
    var added = 0
    for image in dropped.images {
      if attachments.add(image) {
        added += 1
        log("feedback: image dropped \(image.name) (\(image.bytes) B)")
      } else {
        skipped += 1
      }
    }
    if added > 0 {
      statusLabel?.stringValue =
        skipped > 0
        ? "Added \(added) — skipped \(skipped) (a report carries at most \(FeedbackImageRules.maxCount) images)."
        : "Added \(added) image\(added == 1 ? "" : "s")."
    } else if skipped > 0 {
      statusLabel?.stringValue = "Skipped \(skipped) — only images (png, jpg, heic, tiff) can be attached."
    }
    refreshImages()
  }

  @objc private func removeImage(_ sender: NSButton) {
    attachments.remove(at: sender.tag)
    if !attachments.screenshotOn, !capturingScreenshot { screenshotBox?.state = .off }
    refreshImages()
  }

  /// The screenshot's preview is a proper look at the shot that will be sent; an attached file keeps a small thumb.
  static let previewSize = NSSize(width: 320, height: 180)
  static let thumbSide: CGFloat = 56

  /// Grow the window while the preview is shown so it is never squeezed into the form.
  private func resizeForPreview() {
    guard let window else { return }
    let want = Self.height + (attachments.screenshotOn ? Self.previewExtra : 0)
    let cur = window.contentRect(forFrameRect: window.frame)
    guard abs(cur.size.height - want) > 0.5 else { return }
    var frame = window.frameRect(
      forContentRect: NSRect(x: cur.origin.x, y: cur.origin.y, width: cur.size.width, height: want))
    frame.origin.y += cur.size.height - want // keep the top edge where it was
    window.setFrame(frame, display: true, animate: true)
  }

  private func refreshImages() {
    countLabel?.stringValue = attachments.countLine
    attachButton?.isEnabled = attachments.canAdd
    screenshotBox?.isEnabled = attachments.screenshotOn || attachments.canAdd
    if !capturingScreenshot {
      screenshotBox?.state = attachments.screenshotOn ? .on : .off
    }
    guard let thumbsStack else { return }
    for view in thumbsStack.arrangedSubviews {
      thumbsStack.removeArrangedSubview(view)
      view.removeFromSuperview()
    }
    for (index, image) in attachments.images.enumerated() {
      let isShot = image.isScreenshot
      let thumb = NSImageView()
      thumb.translatesAutoresizingMaskIntoConstraints = false
      thumb.imageScaling = .scaleProportionallyUpOrDown
      thumb.wantsLayer = true
      thumb.layer?.cornerRadius = isShot ? 6 : 4
      thumb.layer?.borderWidth = 1
      thumb.layer?.borderColor = NSColor.separatorColor.cgColor
      if let data = Data(base64Encoded: image.data) { thumb.image = NSImage(data: data) }
      thumb.toolTip = isShot ? "Preview — this is the screenshot that will be sent" : image.name

      let remove = ClosureButton.make(isShot ? "Remove screenshot" : "Remove") { [weak self] in
        self?.attachments.remove(at: index)
        if !(self?.attachments.screenshotOn ?? false), !(self?.capturingScreenshot ?? false) {
          self?.screenshotBox?.state = .off
        }
        self?.refreshImages()
      }
      remove.controlSize = .small
      remove.font = NSFont.systemFont(ofSize: 10, weight: .regular)

      let chip: NSStackView
      if isShot {
        // retake the shot right beside the preview — the new capture
        // replaces this screenshot in place (attachments stay, the set never grows).
        let retake = ClosureButton.make("Retake screenshot") { [weak self] in
          self?.beginScreenshotCapture(retake: true)
        }
        retake.controlSize = .small
        retake.font = NSFont.systemFont(ofSize: 10, weight: .regular)
        retake.toolTip = "Capture your whole screen again — replaces this screenshot."
        retake.isEnabled = !capturingScreenshot
        retake.identifier = NSUserInterfaceItemIdentifier("retakeScreenshot")
        let buttons = NSStackView(views: [retake, remove])
        buttons.translatesAutoresizingMaskIntoConstraints = false
        buttons.orientation = .vertical
        buttons.alignment = .leading
        buttons.spacing = 4
        chip = NSStackView(views: [thumb, buttons])
        chip.orientation = .horizontal
        chip.alignment = .top
        chip.spacing = 8
      } else {
        chip = NSStackView(views: [thumb, remove])
        chip.orientation = .vertical
        chip.alignment = .centerX
        chip.spacing = 2
      }
      chip.translatesAutoresizingMaskIntoConstraints = false
      NSLayoutConstraint.activate([
        thumb.widthAnchor.constraint(equalToConstant: isShot ? Self.previewSize.width : Self.thumbSide),
        thumb.heightAnchor.constraint(equalToConstant: isShot ? Self.previewSize.height : Self.thumbSide),
      ])
      thumbsStack.addArrangedSubview(chip)
    }
    resizeForPreview()
  }

  // MARK: — text + send

  func textDidChange(_ notification: Notification) {
    refreshSendButton()
  }

  func controlTextDidChange(_ obj: Notification) {
    refreshSendButton()
  }

  /// What keeps Send disabled right now — nil once both halves are in.
  static func sendGate(email: String, message: String) -> String? {
    if !FeedbackClient.isValidEmail(email) {
      let typed = !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      return typed
        ? "That isn't an email address — Send needs one like you@example.com."
        : "Enter your email address — Send needs one."
    }
    if message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return "Type your message — Send needs something to send."
    }
    return nil
  }

  private func refreshSendButton() {
    let email = emailField?.stringValue ?? ""
    let message = textView?.string ?? ""
    let gate = sending ? nil : Self.sendGate(email: email, message: message)
    sendButton?.isEnabled = !sending && gate == nil
    if let gateNote {
      gateNote.stringValue = gate ?? ""
      gateNote.isHidden = gate == nil
    }
  }

  private func sendTapped() {
    guard let textView, let emailField, !sending else { return }
    let diag = diagnostics()
    guard let payload = FeedbackClient.payload(
      kind: kind,
      email: emailField.stringValue,
      message: textView.string,
      diagnostics: diag,
      images: attachments.images)
    else {
      NSSound.beep()
      return
    }
    sending = true
    sendButton?.isEnabled = false
    sendButton?.title = "Sending…"
    hintLabel?.stringValue = "Sending…"
    log(
      "feedback: \(kind.rawValue) → \(FeedbackClient.endpoint.absoluteString) (\(payload.message.count) chars, \(payload.images?.count ?? 0) images)")

    Task { [weak self] in
      do {
        let id = try await FeedbackClient.send(payload)
        await MainActor.run { [weak self] in
          guard let self else { return }
          if let dir = self.dataDir {
            FeedbackStore.record(
              id: id, kind: self.kind, email: payload.email, message: payload.message, dataDir: dir)
          }
          self.log("feedback: \(self.kind.rawValue) sent (\(id))")
          self.hintLabel?.stringValue = "Sent — thank you."
          self.sending = false
          self.sendButton?.title = "Send"
          DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.window?.close()
          }
        }
      } catch {
        await MainActor.run { [weak self] in
          guard let self else { return }
          let detail = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
          self.log("feedback: \(self.kind.rawValue) failed — \(detail)")
          self.hintLabel?.stringValue = "\(detail) Press Send to try again."
          self.sending = false
          self.sendButton?.title = "Send"
          self.refreshSendButton()
        }
      }
    }
  }
}
