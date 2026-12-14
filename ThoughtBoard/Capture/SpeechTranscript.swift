import Foundation

struct SpeechTranscriptUpdate: Sendable {
    let text: String
    var utteranceStart: TimeInterval? = nil
    var utteranceDuration: TimeInterval? = nil

    /// 整段转写可能带着最后一句的元数据。能定位首尾词时，以文字实际覆盖的录音范围为准。
    mutating func useSegmentRange(start: TimeInterval, lastStart: TimeInterval, lastDuration: TimeInterval) {
        guard start >= 0, lastStart >= start, lastDuration > 0, (lastStart + lastDuration).isFinite else { return }
        utteranceStart = start
        utteranceDuration = lastStart + lastDuration - start
    }
}

/// 识别器可能在同一任务内更正整句、补发完整文本，或在停顿后仅返回下一句。
struct SpeechTranscript {
    private(set) var stable = ""
    private(set) var partial = ""
    private var paused = false
    private var firstStart: TimeInterval?
    private var lastStart: TimeInterval?
    private var lastDuration: TimeInterval?
    private var combinedCurrentRange = false

    var text: String { Self.join(stable, partial) }

    /// 声音停顿只作为线索。后续完整结果仍可以更正当前句。
    mutating func notePause() {
        if !partial.isEmpty { paused = true }
    }

    /// 优先按可用的语音时间范围识别新句，再处理没有有效时间戳的部分结果。
    mutating func update(_ update: SpeechTranscriptUpdate) {
        let incoming = update.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !incoming.isEmpty else { return }
        let start = update.utteranceStart
        let duration = update.utteranceDuration
        if let start, let duration, duration > 0, let lastStart, let lastDuration {
            let end = start + duration
            let lastEnd = lastStart + lastDuration
            if combinedCurrentRange && start >= lastStart - 0.12 && end <= lastEnd + 0.12
                && (start > lastStart + 0.12 || end < lastEnd - 0.12) {
                // 已有覆盖范围更完整的结果，迟到的子段不再覆盖它。
                return
            }
            if !stable.isEmpty, let firstStart, start <= firstStart + 0.12,
               start < lastStart - 0.12, end >= lastEnd - 0.12 {
                // 时间范围覆盖本任务所有已知分段，完整回调可能修正早先识别的词。
                stable = ""
                partial = incoming
                paused = false
                combinedCurrentRange = true
                self.firstStart = start
                self.lastStart = start
                self.lastDuration = duration
                return
            }
        }
        let advances = if let start, let lastStart, let lastDuration, lastDuration > 0 {
            // 重叠的短句可能只是时间戳修正，不能当成新说了一次。
            start > lastStart + 0.15 && start >= lastStart + lastDuration - 0.001
        } else {
            false
        }
        let sameRange = if let start, let lastStart {
            abs(start - lastStart) < 0.12
        } else {
            false
        }

        // 某些系统版本会在只回传单句后，再回传整个识别任务的文字。
        let cumulative = Self.removingKnownPrefix(stable, from: incoming)
        // 进过两次相同的独立句子时，同一时间范围内仍会收到标点校正。
        let sameRepeatedUtterance = sameRange && Self.words(in: incoming) == Self.words(in: partial)
        let revision = advances || sameRepeatedUtterance ? incoming : cumulative ?? incoming
        guard !revision.isEmpty else { return }
        let old = Self.words(in: partial)
        let new = Self.words(in: revision)
        let endedSentence = partial.last.map { "。！？!?.".contains($0) } ?? false
        let corrected = !advances && (Self.correctedRepetition(old, by: new)
            || (!endedSentence && Self.restoresOpening(old, by: new)))
        // 没有可用时间戳时，完整句号、停顿和两个不同的完整句优先于单字纠错。
        let independent = paused && endedSentence && !sameRange && !new.starts(with: old)
            && old != new && (revision.last.map { "。！？!?.".contains($0) } ?? false)
        let similar = !independent && (corrected || Self.isRevision(of: old, by: new))
        if !partial.isEmpty, advances || ((paused || lastDuration != nil) && !sameRange && !similar) {
            stable = text
            partial = ""
            paused = false
            combinedCurrentRange = false
            lastStart = nil
            lastDuration = nil
        } else if corrected || (new.count > old.count && new.starts(with: old)) {
            // 累计结果已经覆盖了停顿两边，继续使用完整的当前句。
            paused = false
            if start == nil { lastDuration = nil }
        }

        partial = revision
        if let start, let duration, duration > 0 {
            if firstStart == nil { firstStart = start }
            lastStart = start
            lastDuration = duration
        }
    }

    /// 续接原文，不因停顿或重新按住而插入段落。
    static func join(_ prefix: String, _ suffix: String) -> String {
        prefix + suffix
    }

    private static func words(in text: String) -> [Character] {
        text.lowercased().filter { !$0.isWhitespace && !$0.isPunctuation }.map { $0 }
    }

    /// 识别器会修正同句中的单字。更大的改写需要连续或有同句的时间证据。
    private static func isRevision(of old: [Character], by new: [Character]) -> Bool {
        if old.starts(with: new) || new.starts(with: old) { return true }
        let prefix = zip(old, new).prefix { $0.0 == $0.1 }.count
        let suffix = zip(old.reversed(), new.reversed()).prefix { $0.0 == $0.1 }.count
        let longer = max(old.count, new.count)
        return longer >= 4 && prefix + suffix == longer - 1
    }

    /// 中间结果可能多报一次叠字，下一次回调同时纠正和补完。只比较同一段的两次
    /// 回调，不在正文中删词。要求叠字前后都有足够的相同文字，不能只凭开头合并。
    private static func correctedRepetition(_ old: [Character], by new: [Character]) -> Bool {
        guard old.count >= 8, new.count > old.count else { return false }
        let split = zip(old, new).prefix { $0 == $1 }.count
        guard split >= 4, old.count - split >= 2 else { return false }
        // 长前缀后只来得及识别一个尾字时，仍可确认多报的单字及随后的补全。
        if split >= 7, old[split] == old[split - 1],
           new.dropFirst(split).starts(with: old.dropFirst(split + 1)) { return true }
        guard old.count - split >= 4 else { return false }
        for length in 1...min(4, old.count - split - 3) {
            guard old[(split - length)..<split] == old[split..<(split + length)] else { continue }
            if new.dropFirst(split).starts(with: old.dropFirst(split + length)) { return true }
        }
        return false
    }

    /// 回调补回句首一两个字，同时更正中间短词并继续补全。要求错词前后
    /// 分别有至少三、四个字连续吻合；只比较当前两次回调，不扫描或改写草稿。
    private static func restoresOpening(_ old: [Character], by new: [Character]) -> Bool {
        guard old.count >= 8, new.count >= old.count + 2 else { return false }
        for offset in 1...2 where new.count > old.count + offset {
            let aligned = new.dropFirst(offset).prefix(old.count)
            let prefix = zip(old, aligned).prefix { $0 == $1 }.count
            guard prefix >= 3, prefix <= old.count - 5 else { continue }
            let suffix = zip(old.reversed(), aligned.reversed()).prefix { $0 == $1 }.count
            if suffix >= 4, old.count - prefix - suffix <= 2 { return true }
        }
        return false
    }

    /// 只去掉已经确认的同任务前缀；新任务或有独立时间范围的重复按实际原文保留。
    private static func removingKnownPrefix(_ prefix: String, from text: String) -> String? {
        let known = words(in: prefix)
        guard !known.isEmpty, words(in: text).starts(with: known) else { return nil }
        var remaining = known.count
        let tail = text.drop(while: { character in
            if character.isPunctuation || character.isWhitespace { return true }
            guard remaining > 0 else { return false }
            remaining -= 1
            return true
        })
        return String(tail)
    }
}

/// 短停顿用于转写分段，语音快记的长停顿从首段转写或之后最近一次有声采样计时。
struct SpeechSilenceDetector {
    let autoStopAfter: TimeInterval?
    private var lastSpeechTime: TimeInterval?
    private var firstTranscriptTime: TimeInterval?
    private var reportedShortPause = false
    private var reportedSilenceLimit = false

    var hasDetectedSpeech: Bool { lastSpeechTime != nil }

    init(autoStopAfter: TimeInterval?) {
        self.autoStopAfter = autoStopAfter
    }

    /// 后续转写可能是识别器校正同一句，不重新开始计时。
    mutating func noteTranscript(at time: TimeInterval) {
        if firstTranscriptTime == nil { firstTranscriptTime = time }
    }

    mutating func sample(voiced: Bool, at time: TimeInterval) -> SpeechCaptureEvent? {
        if voiced {
            lastSpeechTime = time
            reportedShortPause = false
            reportedSilenceLimit = false
            return nil
        }
        if let firstTranscriptTime, let autoStopAfter, !reportedSilenceLimit {
            let silenceStart = max(firstTranscriptTime, lastSpeechTime ?? firstTranscriptTime)
            if time - silenceStart >= autoStopAfter {
                reportedSilenceLimit = true
                return .silenceLimit
            }
        }
        if let lastSpeechTime, time - lastSpeechTime >= 0.75, !reportedShortPause {
            reportedShortPause = true
            return .speechPause
        }
        return nil
    }
}
