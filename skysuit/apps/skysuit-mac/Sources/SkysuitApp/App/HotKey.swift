import AppKit
import Carbon.HIToolbox

final class GlobalHotKey {
  struct Chord: Equatable {
    let keyCode: UInt32
    let modifiers: UInt32
    let label: String
    let id: UInt32

    static let muteToggle = Chord(
      keyCode: UInt32(kVK_ANSI_M),
      modifiers: UInt32(cmdKey | optionKey),
      label: "⌥⌘M",
      id: 1
    )

    static let cleanToggle = Chord(
      keyCode: UInt32(kVK_ANSI_H),
      modifiers: UInt32(cmdKey | optionKey),
      label: "⌥⌘H",
      id: 2
    )

    static let avatarToggle = Chord(
      keyCode: UInt32(kVK_ANSI_A),
      modifiers: UInt32(cmdKey | optionKey),
      label: "⌥⌘A",
      id: 3
    )

    static let disableToggle = Chord(
      keyCode: UInt32(kVK_ANSI_X),
      modifiers: UInt32(cmdKey | optionKey),
      label: "⌥⌘X",
      id: 4
    )

    static let all: [Chord] = [muteToggle, cleanToggle, avatarToggle, disableToggle]
  }

  fileprivate let chord: Chord
  private let onFire: () -> Void
  private let id: EventHotKeyID
  private var hotKeyRef: EventHotKeyRef?
  private var handlerRef: EventHandlerRef?

  init(chord: Chord, onFire: @escaping () -> Void) {
    self.chord = chord
    self.onFire = onFire
    self.id = EventHotKeyID(signature: OSType(0x53574B59), id: chord.id)
  }

  @discardableResult
  func register() -> Bool {
    guard hotKeyRef == nil else { return true }
    var eventType = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard),
      eventKind: UInt32(kEventHotKeyPressed)
    )
    let installStatus = InstallEventHandler(
      GetApplicationEventTarget(),
      globalHotKeyCallback,
      1,
      &eventType,
      Unmanaged.passUnretained(self).toOpaque(),
      &handlerRef
    )
    guard installStatus == noErr else { return false }
    let status = RegisterEventHotKey(
      chord.keyCode,
      chord.modifiers,
      id,
      GetApplicationEventTarget(),
      0,
      &hotKeyRef
    )
    return status == noErr
  }

  func unregister() {
    if let ref = hotKeyRef {
      UnregisterEventHotKey(ref)
      hotKeyRef = nil
    }
    if let handler = handlerRef {
      RemoveEventHandler(handler)
      handlerRef = nil
    }
  }

  fileprivate func fire() {
    let action = onFire
    if Thread.isMainThread {
      action()
    } else {
      DispatchQueue.main.async(execute: action)
    }
  }
}

extension GlobalHotKey.Chord {
  init(action: String, binding: HotkeyBinding) {
    self.init(
      keyCode: binding.keyCode,
      modifiers: binding.modifiers,
      label: binding.label,
      id: HotkeyAction.chordId(action) ?? 0
    )
  }
}

private let globalHotKeyCallback: EventHandlerUPP = { _, eventRef, userData in
  guard let userData, let eventRef else { return noErr }
  let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
  var pressed = EventHotKeyID()
  let status = GetEventParameter(
    eventRef,
    EventParamName(kEventParamDirectObject),
    EventParamType(typeEventHotKeyID),
    nil,
    MemoryLayout<EventHotKeyID>.size,
    nil,
    &pressed
  )
  if status == noErr && pressed.id != hotKey.chord.id {
    return OSStatus(eventNotHandledErr)
  }
  hotKey.fire()
  return noErr
}
