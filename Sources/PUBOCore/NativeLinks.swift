import Foundation

internal enum MarkdownSpan: Equatable, Sendable {
    case plain(Range<Int>)
    case protected(Range<Int>)
    case bareURL(Range<Int>)

    var range: Range<Int> {
        switch self {
        case .plain(let range), .protected(let range), .bareURL(let range):
            return range
        }
    }
}

internal enum MarkdownSpanScanner {
    private struct BacktickRun {
        let start: Int
        let end: Int
        let line: Int
    }

    static func scan(_ text: String) -> [MarkdownSpan] {
        scan(Array(text.unicodeScalars))
    }

    static func scan(_ scalars: [Unicode.Scalar]) -> [MarkdownSpan] {
        let count = scalars.count
        guard count > 0 else { return [] }

        var spans: [MarkdownSpan] = []
        var plainStart: Int? = nil

        // Lazily initialized on first backtick / bare Markdown link opener.
        var backtickRunsByLength: [Int: [BacktickRun]]? = nil
        var backtickCursorByLength: [Int: Int] = [:]
        var parenBase = 0
        var matchingCloseParen: [Int]? = nil

        func flushPlain(upTo boundary: Int) {
            if let start = plainStart, start < boundary {
                spans.append(.plain(start..<boundary))
            }
            plainStart = nil
        }

        func ensureBacktickIndex(from firstTick: Int, startLine: Int) {
            guard backtickRunsByLength == nil else { return }
            var byLength: [Int: [BacktickRun]] = [:]
            var line = startLine
            var j = firstTick
            while j < count {
                let value = scalars[j].value
                if value == 0x60 { // `
                    let runStart = j
                    while j < count, scalars[j].value == 0x60 {
                        j += 1
                    }
                    let length = j - runStart
                    byLength[length, default: []].append(BacktickRun(start: runStart, end: j, line: line))
                } else {
                    if value == 0x0A || value == 0x0D { // \n or \r
                        line += 1
                    }
                    j += 1
                }
            }
            backtickRunsByLength = byLength
        }

        func ensureParenIndex(from firstOpenParen: Int) {
            guard matchingCloseParen == nil else { return }
            parenBase = firstOpenParen
            var matched = [Int](repeating: -1, count: count - firstOpenParen)
            var stack: [Int] = []
            var j = firstOpenParen
            while j < count {
                let scalar = scalars[j]
                let value = scalar.value
                if value <= 0x20 || value == 0x7F || (value >= 0x80 && scalar.properties.isWhitespace) {
                    stack.removeAll(keepingCapacity: true)
                } else if value == 0x28 { // (
                    stack.append(j)
                } else if value == 0x29 { // )
                    if let open = stack.popLast() {
                        matched[open - firstOpenParen] = j
                    }
                }
                j += 1
            }
            matchingCloseParen = matched
        }

        var i = 0
        var currentLine = 0

        while i < count {
            let value = scalars[i].value

            // 1. Backtick runs: fenced blocks (k >= 3, multi-line) & exact-k inline code (k < 3, single-line).
            if value == 0x60 { // `
                ensureBacktickIndex(from: i, startLine: currentLine)
                var runEnd = i + 1
                while runEnd < count, scalars[runEnd].value == 0x60 {
                    runEnd += 1
                }
                let length = runEnd - i
                if let runs = backtickRunsByLength?[length] {
                    var cursor = backtickCursorByLength[length] ?? 0
                    while cursor < runs.count, runs[cursor].start <= i {
                        cursor += 1
                    }
                    backtickCursorByLength[length] = cursor
                    if cursor < runs.count {
                        let closer = runs[cursor]
                        if length >= 3 || closer.line == currentLine {
                            backtickCursorByLength[length] = cursor + 1
                            flushPlain(upTo: i)
                            spans.append(.protected(i..<closer.end))
                            i = closer.end
                            currentLine = closer.line
                            continue
                        }
                    }
                }
                // Unclosed run: mark ALL k backticks plain and jump past the entire run.
                if plainStart == nil { plainStart = i }
                i = runEnd
                continue
            }

            // 2. Markdown link: [label](destination)
            if value == 0x5B { // [
                let labelStart = i + 1
                var j = labelStart
                while j < count {
                    let lv = scalars[j].value
                    if lv == 0x5D || lv == 0x5B || lv == 0x0A || lv == 0x0D { // ] [ \n \r
                        break
                    }
                    j += 1
                }
                if j > labelStart, j < count, scalars[j].value == 0x5D {
                    let openParen = j + 1
                    if openParen < count, scalars[openParen].value == 0x28 { // (
                        let destStart = openParen + 1
                        if destStart < count {
                            if scalars[destStart].value == 0x3C { // <...> angle-bracket destination
                                let innerStart = destStart + 1
                                var p = innerStart
                                while p < count {
                                    let pv = scalars[p].value
                                    if pv == 0x3E || pv == 0x3C || pv == 0x0A || pv == 0x0D { // > < \n \r
                                        break
                                    }
                                    p += 1
                                }
                                if p > innerStart, p < count, scalars[p].value == 0x3E {
                                    let closeParen = p + 1
                                    if closeParen < count, scalars[closeParen].value == 0x29 { // )
                                        let linkEnd = closeParen + 1
                                        flushPlain(upTo: i)
                                        spans.append(.protected(i..<linkEnd))
                                        i = linkEnd
                                        continue
                                    }
                                }
                            } else { // Balanced-parenthesis bare destination (arbitrary nesting depth)
                                ensureParenIndex(from: openParen)
                                if let table = matchingCloseParen, openParen >= parenBase {
                                    let closeParen = table[openParen - parenBase]
                                    if closeParen > destStart {
                                        let linkEnd = closeParen + 1
                                        flushPlain(upTo: i)
                                        spans.append(.protected(i..<linkEnd))
                                        i = linkEnd
                                        continue
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // 3. Angle-bracket autolink: <http://...> / <https://...>
            if value == 0x3C { // <
                if let afterScheme = matchHTTPScheme(in: scalars, at: i + 1) {
                    var p = afterScheme
                    while p < count {
                        let scalar = scalars[p]
                        let pv = scalar.value
                        if pv == 0x3E || pv == 0x3C || pv <= 0x20 || pv == 0x7F || (pv >= 0x80 && scalar.properties.isWhitespace) {
                            break
                        }
                        p += 1
                    }
                    if p > afterScheme, p < count, scalars[p].value == 0x3E { // >
                        let autolinkEnd = p + 1
                        flushPlain(upTo: i)
                        spans.append(.protected(i..<autolinkEnd))
                        i = autolinkEnd
                        continue
                    }
                }
            }

            // 4. Bare URL: http://... / https://...
            if value == 0x68 { // h
                if let afterScheme = matchHTTPScheme(in: scalars, at: i) {
                    var p = afterScheme
                    while p < count, isBareURLScalar(scalars[p].value) {
                        p += 1
                    }
                    if p > afterScheme {
                        flushPlain(upTo: i)
                        spans.append(.bareURL(i..<p))
                        i = p
                        continue
                    }
                }
            }

            // Plain scalar
            if plainStart == nil { plainStart = i }
            if value == 0x0A || value == 0x0D { // \n or \r
                currentLine += 1
            }
            i += 1
        }

        flushPlain(upTo: count)
        return spans
    }

    private static func matchHTTPScheme(in scalars: [Unicode.Scalar], at start: Int) -> Int? {
        let count = scalars.count
        var idx = start
        guard idx < count, scalars[idx].value == 0x68 else { return nil } // h
        idx += 1
        guard idx < count, scalars[idx].value == 0x74 else { return nil } // t
        idx += 1
        guard idx < count, scalars[idx].value == 0x74 else { return nil } // t
        idx += 1
        guard idx < count, scalars[idx].value == 0x70 else { return nil } // p
        idx += 1
        if idx < count, scalars[idx].value == 0x73 { // optional s
            idx += 1
        }
        guard idx < count, scalars[idx].value == 0x3A else { return nil } // :
        idx += 1
        guard idx < count, scalars[idx].value == 0x2F else { return nil } // /
        idx += 1
        guard idx < count, scalars[idx].value == 0x2F else { return nil } // /
        return idx + 1
    }

    private static func isBareURLScalar(_ value: UInt32) -> Bool {
        switch value {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, // 0-9 A-Z a-z
             0x21, 0x23...0x2F, 0x3A, 0x3B, 0x3D, 0x3F, 0x40, 0x5B, 0x5D, 0x5F, 0x7E:
            // ! # $ % & ' ( ) * + , - . / : ; = ? @ [ ] _ ~
            return true
        default:
            return false
        }
    }
}

public enum NativeLink: Equatable, Sendable {
    private static let localSystemUsernames: Set<String> = ["system.actor", "system.relay", "system.proxy"]

    private struct MentionScanResult {
        let rawEnd: Int
        let handleEnd: Int?
    }

    case note(String), user(String), handle(String, String?), tag(String)
    public init?(_ url: URL) {
        guard url.scheme == "https", url.host?.lowercased() == "bolubo.com", url.port == nil || url.port == 443, url.user == nil, url.password == nil else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        if parts.count == 2, parts[0] == "notes", Self.identifier(parts[1]) { self = .note(parts[1]) }
        else if parts.count == 2, parts[0] == "users", Self.identifier(parts[1]) { self = .user(parts[1]) }
        else if parts.count == 2, parts[0] == "tags", !parts[1].isEmpty { self = .tag(parts[1]) }
        else if parts.count == 1, parts[0].hasPrefix("@") {
            let handle = parts[0].dropFirst().split(separator: "@", omittingEmptySubsequences: false).map(String.init)
            if handle.count == 1 {
                guard Self.isLocalUsername(handle[0]) else { return nil }
                self = .handle(handle[0], nil)
            } else if handle.count == 2 {
                guard Self.isRemoteUsername(handle[0]), Self.isRemoteHost(handle[1]) else { return nil }
                self = .handle(handle[0], handle[1])
            } else {
                return nil
            }
        } else { return nil }
    }
    public static func identifier(_ string: String) -> Bool {
        !string.isEmpty && string.utf8.allSatisfy(isASCIILetterOrDigit)
    }
    public static func publicURL(_ string: String) -> URL? {
        guard let url = URL(string: string), ["https", "http"].contains(url.scheme), let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return nil }
        return url
    }
    public static func isRemoteUsername(_ value: String) -> Bool {
        let bytes = value.utf8
        guard (1...128).contains(bytes.count), let first = bytes.first, let last = bytes.last,
              isWord(first), isWord(last) else { return false }
        return bytes.allSatisfy { isWord($0) || $0 == 45 || $0 == 46 }
    }
    public static func isRemoteHost(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= 259 else { return false }
        let parts = value.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard let domain = parts.first, !domain.isEmpty, domain.utf8.count <= 253 else { return false }
        if parts.count == 2 {
            let port = parts[1]
            guard (1...5).contains(port.utf8.count), port.utf8.allSatisfy({ (48...57).contains($0) }),
                  let number = UInt16(port), number > 0 else { return false }
        }
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        return labels.allSatisfy { label in
            let bytes = label.utf8
            guard (1...63).contains(bytes.count), let first = bytes.first, let last = bytes.last,
                  isASCIILetterOrDigit(first), isASCIILetterOrDigit(last) else { return false }
            return bytes.allSatisfy { isASCIILetterOrDigit($0) || $0 == 45 }
        }
    }
    public static func trimURLToken(_ token: String) -> (cleaned: String, trailing: String) {
        let scalars = token.unicodeScalars
        var openParens = 0
        var closeParens = 0
        var openBrackets = 0
        var closeBrackets = 0
        for scalar in scalars {
            switch scalar.value {
            case 0x28: openParens += 1    // (
            case 0x29: closeParens += 1   // )
            case 0x5B: openBrackets += 1  // [
            case 0x5D: closeBrackets += 1 // ]
            default: break
            }
        }
        var end = scalars.endIndex
        while end > scalars.startIndex {
            let previous = scalars.index(before: end)
            switch scalars[previous].value {
            case 0x2E, 0x2C, 0x3B, 0x3A, 0x21, 0x3F, 0x27: // . , ; : ! ? '
                end = previous
            case 0x29: // )
                if closeParens > openParens {
                    closeParens -= 1
                    end = previous
                } else {
                    return (String(token[..<end]), String(token[end...]))
                }
            case 0x5D: // ]
                if closeBrackets > openBrackets {
                    closeBrackets -= 1
                    end = previous
                } else {
                    return (String(token[..<end]), String(token[end...]))
                }
            default:
                return (String(token[..<end]), String(token[end...]))
            }
        }
        return (String(token[..<end]), String(token[end...]))
    }
    public static func linkedText(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        let scalars = Array(text.unicodeScalars)
        var output = ""
        var cursor = 0
        var changed = false

        func emit(from tokenStart: Int, to tokenEnd: Int, replacement: String) {
            if !changed {
                output.reserveCapacity(scalars.count + 32)
                changed = true
            }
            if tokenStart > cursor {
                output.unicodeScalars.append(contentsOf: scalars[cursor..<tokenStart])
            }
            output.append(replacement)
            cursor = tokenEnd
        }

        for span in MarkdownSpanScanner.scan(scalars) {
            switch span {
            case .protected:
                continue
            case .bareURL(let range):
                let token = makeString(scalars, range)
                let trimmed = trimURLToken(token)
                if publicURL(trimmed.cleaned) != nil {
                    emit(from: range.lowerBound, to: range.upperBound, replacement: "<\(trimmed.cleaned)>\(trimmed.trailing)")
                }
            case .plain(let range):
                var idx = range.lowerBound
                while idx < range.upperBound {
                    let value = scalars[idx].value
                    if value == 0x40, let scan = scanMention(in: scalars, from: idx, limit: range.upperBound) {
                        if let handleEnd = scan.handleEnd {
                            let handle = makeString(scalars, idx..<handleEnd)
                            let trailing = handleEnd < scan.rawEnd ? makeString(scalars, handleEnd..<scan.rawEnd) : ""
                            var url = URLComponents(string: "https://bolubo.com")!
                            url.path = "/" + handle
                            if let address = url.url {
                                emit(from: idx, to: scan.rawEnd, replacement: "[\(handle)](\(address.absoluteString))\(trailing)")
                            }
                        }
                        idx = scan.rawEnd
                    } else if value == 0x23, let tagEnd = scanHashtag(in: scalars, from: idx, limit: range.upperBound) {
                        let rawTag = makeString(scalars, idx..<tagEnd)
                        var url = URLComponents(string: "https://bolubo.com")!
                        url.path = "/tags/" + makeString(scalars, (idx + 1)..<tagEnd)
                        if let address = url.url {
                            emit(from: idx, to: tagEnd, replacement: "[\(rawTag)](\(address.absoluteString))")
                        }
                        idx = tagEnd
                    } else {
                        idx += 1
                    }
                }
            }
        }

        if !changed { return text }
        if cursor < scalars.count {
            output.unicodeScalars.append(contentsOf: scalars[cursor..<scalars.count])
        }
        return output
    }

    private static func scanMention(in scalars: [Unicode.Scalar], from start: Int, limit: Int) -> MentionScanResult? {
        if start > 0, blocksMentionOrTagPrefix(scalars[start - 1]) {
            return nil
        }
        var idx = start + 1
        let userStart = idx
        while idx < limit, isHandleScalarValue(scalars[idx].value) {
            idx += 1
        }
        guard idx > userStart else { return nil }

        var atCount = 0
        var secondAt = start
        while idx < limit, scalars[idx].value == 0x40 { // @
            atCount += 1
            if atCount == 1 { secondAt = idx }
            idx += 1
            while idx < limit, isHandleScalarValue(scalars[idx].value) {
                idx += 1
            }
            while idx < limit, scalars[idx].value == 0x3A { // :
                var probe = idx
                while probe < limit, scalars[probe].value == 0x3A {
                    probe += 1
                }
                guard probe < limit, isASCIIWordValue(scalars[probe].value) else { break }
                idx = probe + 1
                while idx < limit, isHandleScalarValue(scalars[idx].value) {
                    idx += 1
                }
            }
        }

        let rawEnd = idx
        if rawEnd == limit, limit < scalars.count, isHandleScalarValue(scalars[limit].value) {
            return MentionScanResult(rawEnd: rawEnd, handleEnd: nil)
        }
        if atCount >= 2 {
            return MentionScanResult(rawEnd: rawEnd, handleEnd: nil)
        }

        var handleEnd = rawEnd
        while handleEnd > userStart, scalars[handleEnd - 1].value == 0x2E { // .
            handleEnd -= 1
        }

        let validHandle: Bool
        if atCount == 0 {
            validHandle = isLocalUsername(makeString(scalars, userStart..<handleEnd))
        } else {
            let user = makeString(scalars, userStart..<secondAt)
            let host = makeString(scalars, (secondAt + 1)..<handleEnd)
            validHandle = isRemoteUsername(user) && isRemoteHost(host)
        }
        return MentionScanResult(rawEnd: rawEnd, handleEnd: validHandle ? handleEnd : nil)
    }

    private static func scanHashtag(in scalars: [Unicode.Scalar], from start: Int, limit: Int) -> Int? {
        if start > 0, blocksMentionOrTagPrefix(scalars[start - 1]) {
            return nil
        }
        var idx = start + 1
        let bodyStart = idx
        while idx < limit, isHashtagScalar(scalars[idx]) {
            idx += 1
        }
        return idx > bodyStart ? idx : nil
    }

    private static func isLocalUsername(_ value: String) -> Bool {
        !value.isEmpty && (value.utf8.allSatisfy(isWord) || localSystemUsernames.contains(value))
    }
    private static func isWord(_ byte: UInt8) -> Bool { isASCIIWordValue(UInt32(byte)) }
    private static func isASCIILetterOrDigit(_ byte: UInt8) -> Bool { isASCIILetterOrDigitValue(UInt32(byte)) }

    fileprivate static func isASCIILetterOrDigitValue(_ value: UInt32) -> Bool {
        switch value {
        case 0x30...0x39, 0x41...0x5A, 0x61...0x7A: return true
        default: return false
        }
    }
    private static func isASCIIWordValue(_ value: UInt32) -> Bool {
        isASCIILetterOrDigitValue(value) || value == 0x5F
    }
    private static func isHandleScalarValue(_ value: UInt32) -> Bool {
        isASCIIWordValue(value) || value == 0x2D || value == 0x2E
    }
    private static func isUnicodeWord(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        if value < 0x80 {
            return isASCIIWordValue(value)
        }
        let props = scalar.properties
        if props.isAlphabetic || props.isJoinControl { return true }
        switch props.generalCategory {
        case .decimalNumber, .nonspacingMark, .spacingMark, .enclosingMark, .connectorPunctuation:
            return true
        default:
            return false
        }
    }
    private static func blocksMentionOrTagPrefix(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        return value == 0x40 || value == 0x2F || isUnicodeWord(scalar)
    }
    private static func isHashtagScalar(_ scalar: Unicode.Scalar) -> Bool {
        let value = scalar.value
        if value < 0x80 {
            return isASCIIWordValue(value)
        }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber:
            return true
        default:
            return false
        }
    }
    fileprivate static func makeString(_ scalars: [Unicode.Scalar], _ range: Range<Int>) -> String {
        String(String.UnicodeScalarView(scalars[range]))
    }
}

public enum CustomEmoji {
    public struct Shortcode: Equatable, Sendable {
        public let name: String
        public let host: String?
        public init(name: String, host: String?) {
            self.name = name
            self.host = host
        }
        public var lookupKey: String { host.map { "\(name)@\($0)" } ?? name }
        public var canonicalReaction: String { host.map { ":\(name)@\($0):" } ?? ":\(name):" }
        public var isLocal: Bool { host == nil }
    }

    public static func parse(_ token: String) -> Shortcode? {
        guard token.hasPrefix(":"), token.hasSuffix(":"), token.utf8.count >= 3 else { return nil }
        let inner = String(token.dropFirst().dropLast())
        let segments = inner.split(separator: "@", omittingEmptySubsequences: false)
        guard segments.count == 1 || segments.count == 2 else { return nil }
        let name = String(segments[0])
        guard !name.isEmpty, name.utf8.allSatisfy(isEmojiNameByte) else { return nil }
        if segments.count == 1 { return Shortcode(name: name, host: nil) }
        let host = String(segments[1])
        if host == "." { return Shortcode(name: name, host: nil) }
        guard NativeLink.isRemoteHost(host) else { return nil }
        return Shortcode(name: name, host: host)
    }

    public static func normalizedReaction(_ reaction: String) -> String {
        parse(reaction)?.canonicalReaction ?? reaction
    }

    public static func sameReaction(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs else { return lhs == rhs }
        return normalizedReaction(lhs) == normalizedReaction(rhs)
    }

    public static func urlString(for token: String, remoteEmojis: JSONValue, localLookup: (String) -> String?) -> String? {
        guard let parsed = parse(token) else { return nil }
        if let remote = remoteEmojis[parsed.lookupKey].string, !remote.isEmpty { return remote }
        if parsed.isLocal {
            if let fallback = remoteEmojis[parsed.name + "@."].string, !fallback.isEmpty { return fallback }
            if let local = localLookup(parsed.name), !local.isEmpty { return local }
        }
        return nil
    }

    public static func parts(in text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let scalars = Array(text.unicodeScalars)
        var result: [String] = []
        var cursor = 0

        for span in MarkdownSpanScanner.scan(scalars) {
            guard case .plain(let range) = span else { continue }
            var idx = range.lowerBound
            while idx < range.upperBound {
                if scalars[idx].value == 0x3A,
                   let tokenEnd = scanShortcode(in: scalars, from: idx, limit: range.upperBound) {
                    if idx > cursor {
                        result.append(NativeLink.makeString(scalars, cursor..<idx))
                    }
                    result.append(NativeLink.makeString(scalars, idx..<tokenEnd))
                    cursor = tokenEnd
                    idx = tokenEnd
                } else {
                    idx += 1
                }
            }
        }

        if result.isEmpty {
            return [text]
        }
        if cursor < scalars.count {
            result.append(NativeLink.makeString(scalars, cursor..<scalars.count))
        }
        return result
    }

    private static func scanShortcode(in scalars: [Unicode.Scalar], from start: Int, limit: Int) -> Int? {
        if start > 0, NativeLink.isASCIILetterOrDigitValue(scalars[start - 1].value) {
            return nil
        }

        var idx = start + 1
        let nameStart = idx
        while idx < limit, isEmojiNameScalarValue(scalars[idx].value) {
            idx += 1
        }
        guard idx > nameStart, idx < limit else { return nil }

        if scalars[idx].value == 0x40 { // @
            idx += 1
            guard idx < limit else { return nil }
            if scalars[idx].value == 0x2E { // . -> :name@.:
                let afterDot = idx + 1
                guard afterDot < limit, scalars[afterDot].value == 0x3A else { return nil }
                idx = afterDot
            } else {
                let hostStart = idx
                while idx < limit {
                    let value = scalars[idx].value
                    if NativeLink.isASCIILetterOrDigitValue(value) || value == 0x2D || value == 0x2E {
                        idx += 1
                    } else {
                        break
                    }
                }
                guard idx > hostStart, idx < limit else { return nil }
                if scalars[idx].value == 0x3A { // Could be :port: or closing :
                    var portEnd = idx + 1
                    var digits = 0
                    while portEnd < limit, digits < 6, (0x30...0x39).contains(scalars[portEnd].value) {
                        portEnd += 1
                        digits += 1
                    }
                    if (1...5).contains(digits), portEnd < limit, scalars[portEnd].value == 0x3A {
                        idx = portEnd
                    }
                }
            }
        }

        guard idx < limit, scalars[idx].value == 0x3A else { return nil }
        let end = idx + 1
        if end < scalars.count, NativeLink.isASCIILetterOrDigitValue(scalars[end].value) {
            return nil
        }
        let token = NativeLink.makeString(scalars, start..<end)
        guard parse(token) != nil else { return nil }
        return end
    }

    private static func isEmojiNameByte(_ byte: UInt8) -> Bool {
        isEmojiNameScalarValue(UInt32(byte))
    }

    private static func isEmojiNameScalarValue(_ value: UInt32) -> Bool {
        switch value {
        case 0x2B, 0x2D, 0x30...0x39, 0x41...0x5A, 0x5F, 0x61...0x7A: return true
        default: return false
        }
    }
}
