import AppKit

enum TranscriptInkEffect: String, Equatable {
  case plain
  case morph
  case typewriter
}

struct TranscriptInk: Equatable {
  let effect: TranscriptInkEffect
  let wordMs: Double
  let fadeMs: Double
  let charMs: Double

  static let plain = TranscriptInk(effect: .plain)

  init(effect: TranscriptInkEffect, wordMs: Double = 45, fadeMs: Double = 220, charMs: Double = 26) {
    self.effect = effect
    self.wordMs = wordMs
    self.fadeMs = fadeMs
    self.charMs = charMs
  }

  static func from(_ look: SkinLook) -> TranscriptInk {
    guard let behaviour = look.behaviour("transcript-ink"),
          let raw = behaviour.params?["effect"]?.stringValue,
          let effect = TranscriptInkEffect(rawValue: raw) else { return .plain }
    return TranscriptInk(
      effect: effect,
      wordMs: behaviour.params?["wordMs"]?.doubleValue ?? 45,
      fadeMs: behaviour.params?["fadeMs"]?.doubleValue ?? 220,
      charMs: behaviour.params?["charMs"]?.doubleValue ?? 26
    )
  }
}

enum TranscriptInkMath {
  static func words(_ text: String) -> [String] {
    text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
  }

  struct WordDiff: Equatable {
    let prefix: Int
    let suffix: Int
    let changed: Range<Int>
  }

  static func diff(old: [String], new: [String]) -> WordDiff {
    var prefix = 0
    while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] { prefix += 1 }
    var suffix = 0
    while suffix < old.count - prefix, suffix < new.count - prefix,
          old[old.count - 1 - suffix] == new[new.count - 1 - suffix] {
      suffix += 1
    }
    let upper = max(prefix, new.count - suffix)
    return WordDiff(prefix: prefix, suffix: suffix, changed: prefix..<upper)
  }

  static func morphStarts(
    oldTokens: [String], oldStarts: [Double],
    newTokens: [String], now: Double, wordMs: Double
  ) -> [Double] {
    let d = diff(old: oldTokens, new: newTokens)
    var starts = Array(repeating: now, count: newTokens.count)
    for i in 0..<min(d.prefix, oldStarts.count) { starts[i] = oldStarts[i] }
    for i in d.changed {
      starts[i] = now + Double(i - d.changed.lowerBound) * wordMs / 1000
    }
    let suffix = d.suffix
    if suffix > 0 {
      let oldBase = oldStarts.count - suffix
      let newBase = newTokens.count - suffix
      for k in 0..<suffix where oldBase + k < oldStarts.count {
        starts[newBase + k] = oldStarts[oldBase + k]
      }
    }
    return starts
  }

  static func progress(now: Double, start: Double, duration: Double) -> Double {
    guard duration > 0 else { return now >= start ? 1 : 0 }
    let t = max(0, min(1, (now - start) / duration))
    return 1 - pow(1 - t, 3)
  }

  static func revealedCount(base: Int, elapsed: Double, charMs: Double, total: Int) -> Int {
    guard charMs > 0 else { return total }
    let typed = Int(max(0, elapsed) * 1000 / charMs)
    return max(0, min(total, base + typed))
  }

  static func commonPrefix(_ a: String, _ b: String) -> Int {
    let x = Array(a), y = Array(b)
    var i = 0
    while i < x.count, i < y.count, x[i] == y[i] { i += 1 }
    return i
  }
}
