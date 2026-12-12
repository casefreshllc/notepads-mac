import Foundation

/// Works out simple arithmetic typed before an "=".
///
/// - Operators: + - x (also X × *) and / (also ÷), with normal order of operations.
/// - "1/2" with no spaces is a fraction; "1 / 2" (with a space) is division. "1 1/2" is a mixed number.
/// - Decimals, commas (1,250) and money ($10) are understood. If any number has a $, the answer does too.
/// - It needs at least one operator, so "4 =" or "1/2 =" leave the text alone.
enum QuickMath {

    /// `text` is everything on the line before the "=" that was just typed.
    /// Returns the formatted answer, or nil when there's nothing to calculate.
    static func answer(for text: String) -> String? {
        guard let expression = extractExpression(text) else { return nil }
        var parser = Parser(expression)
        guard let tokens = parser.parse(), tokens.count >= 3,
              let result = evaluate(tokens) else { return nil }
        return format(result, parser.flags)
    }

    // MARK: - Exact fractions (so 0.1 + 0.2 = 0.3, and 1/3 x 3 = 1)

    struct Fraction {
        let n: Int
        let d: Int

        init?(_ numerator: Int, _ denominator: Int) {
            // Int.min can't be negated or made positive, so treat it as too big.
            guard denominator != 0, numerator != Int.min, denominator != Int.min else { return nil }
            let divisor = max(Self.gcd(abs(numerator), abs(denominator)), 1)
            let sign = denominator < 0 ? -1 : 1
            n = sign * numerator / divisor
            d = sign * denominator / divisor
        }

        static func gcd(_ a: Int, _ b: Int) -> Int {
            var a = a, b = b
            while b != 0 { (a, b) = (b, a % b) }
            return a
        }

        var double: Double { Double(n) / Double(d) }

        func negated() -> Fraction? { Fraction(-n, d) }

        func adding(_ other: Fraction) -> Fraction? {
            let (a, o1) = n.multipliedReportingOverflow(by: other.d)
            let (b, o2) = other.n.multipliedReportingOverflow(by: d)
            let (top, o3) = a.addingReportingOverflow(b)
            let (bottom, o4) = d.multipliedReportingOverflow(by: other.d)
            if o1 || o2 || o3 || o4 { return nil }
            return Fraction(top, bottom)
        }

        func subtracting(_ other: Fraction) -> Fraction? {
            guard let negative = other.negated() else { return nil }
            return adding(negative)
        }

        func multiplying(_ other: Fraction) -> Fraction? {
            let (top, o1) = n.multipliedReportingOverflow(by: other.n)
            let (bottom, o2) = d.multipliedReportingOverflow(by: other.d)
            if o1 || o2 { return nil }
            return Fraction(top, bottom)
        }

        func dividing(_ other: Fraction) -> Fraction? {
            guard other.n != 0 else { return nil }
            let (top, o1) = n.multipliedReportingOverflow(by: other.d)
            let (bottom, o2) = d.multipliedReportingOverflow(by: other.n)
            if o1 || o2 { return nil }
            return Fraction(top, bottom)
        }
    }

    struct Flags {
        var money = false
        var decimal = false
        var fraction = false
        var commas = false
    }

    enum Token {
        case number(Fraction)
        case op(Character)
    }

    // MARK: - Finding the expression

    private static let allowed: Set<Character> = Set("0123456789 $,./+-xX×*÷")

    private static func isDigit(_ char: Character?) -> Bool {
        guard let char else { return false }
        return char.isASCII && char.isNumber
    }

    private static func isNumberStart(_ chars: [Character], _ k: Int) -> Bool {
        let char = chars[k]
        let next: Character? = k + 1 < chars.count ? chars[k + 1] : nil
        if isDigit(char) { return true }
        switch char {
        case "$": return isDigit(next) || next == "." || next == "-"
        case ".": return isDigit(next)
        case "-": return isDigit(next) || next == "$" || next == "."
        default: return false
        }
    }

    /// The math at the end of the line, e.g. "Total: $10 x 5 " → "$10 x 5".
    static func extractExpression(_ text: String) -> String? {
        let chars = Array(text)
        var start = chars.count
        while start > 0, allowed.contains(chars[start - 1]) { start -= 1 }
        while start < chars.count, !isNumberStart(chars, start) { start += 1 }
        guard start < chars.count else { return nil }

        // Don't grab the tail of something else, like the "30" in "10:30 + 5".
        if start > 0 {
            let previous = chars[start - 1]
            guard previous == " " || previous == "\t" || previous == "(" || previous == "[" else { return nil }
        }

        var end = chars.count
        while end > start, chars[end - 1] == " " { end -= 1 }
        return String(chars[start..<end])
    }

    // MARK: - Reading numbers and operators

    struct Parser {
        let chars: [Character]
        var i = 0
        var flags = Flags()

        init(_ text: String) { chars = Array(text) }

        private func peek(_ offset: Int = 0) -> Character? {
            i + offset < chars.count ? chars[i + offset] : nil
        }

        private mutating func skipSpaces() {
            while peek() == " " { i += 1 }
        }

        private mutating func readDigits(allowCommas: Bool) -> String? {
            var digits = ""
            while let char = peek() {
                if QuickMath.isDigit(char) {
                    digits.append(char)
                    i += 1
                } else if allowCommas, char == ",", !digits.isEmpty, QuickMath.isDigit(peek(1)) {
                    flags.commas = true
                    i += 1
                } else {
                    break
                }
            }
            return digits.isEmpty ? nil : digits
        }

        /// "3/4" starting at `k` with no spaces inside; returns the fraction and where it ends.
        private func fraction(at k: Int) -> (Fraction, Int)? {
            var j = k
            var top = ""
            while j < chars.count, QuickMath.isDigit(chars[j]) { top.append(chars[j]); j += 1 }
            guard !top.isEmpty, j < chars.count, chars[j] == "/" else { return nil }
            j += 1
            var bottom = ""
            while j < chars.count, QuickMath.isDigit(chars[j]) { bottom.append(chars[j]); j += 1 }
            guard !bottom.isEmpty, let t = Int(top), let b = Int(bottom), let value = Fraction(t, b) else { return nil }
            return (value, j)
        }

        private mutating func readNumber() -> Fraction? {
            var negative = false
            if peek() == "-" { negative = true; i += 1 }
            if peek() == "$" { flags.money = true; i += 1 }
            if !negative, peek() == "-" { negative = true; i += 1 }   // $-5

            var value: Fraction
            let whole = readDigits(allowCommas: true)

            if peek() == ".", QuickMath.isDigit(peek(1)) {
                // Decimal: 12.5, .75
                i += 1
                guard let decimals = readDigits(allowCommas: false), decimals.count <= 15,
                      let top = Int((whole ?? "0") + decimals) else { return nil }
                var bottom = 1
                for _ in 0..<decimals.count { bottom *= 10 }
                guard let decimalValue = Fraction(top, bottom) else { return nil }
                flags.decimal = true
                value = decimalValue
            } else if let whole, let wholeNumber = Int(whole) {
                if peek() == "/", QuickMath.isDigit(peek(1)) {
                    // Fraction written with no spaces: 1/2
                    i += 1
                    guard let bottomText = readDigits(allowCommas: false), let bottom = Int(bottomText),
                          let fractionValue = Fraction(wholeNumber, bottom) else { return nil }
                    flags.fraction = true
                    value = fractionValue
                } else {
                    guard let integer = Fraction(wholeNumber, 1) else { return nil }
                    value = integer
                    // Mixed number: "1 1/2"
                    var j = i
                    while j < chars.count, chars[j] == " " { j += 1 }
                    if j > i, let found = fraction(at: j), let mixed = value.adding(found.0) {
                        value = mixed
                        i = found.1
                        flags.fraction = true
                    }
                }
            } else {
                return nil
            }

            if negative {
                guard let flipped = value.negated() else { return nil }
                value = flipped
            }
            return value
        }

        private mutating func readOperator() -> Character? {
            guard let char = peek() else { return nil }
            switch char {
            case "+": i += 1; return "+"
            case "-": i += 1; return "-"
            case "x", "X", "×", "*": i += 1; return "*"
            case "/", "÷": i += 1; return "/"
            default: return nil
            }
        }

        mutating func parse() -> [Token]? {
            skipSpaces()
            guard let first = readNumber() else { return nil }
            var tokens: [Token] = [.number(first)]
            while true {
                skipSpaces()
                if i >= chars.count { break }
                guard let op = readOperator() else { return nil }
                skipSpaces()
                guard let number = readNumber() else { return nil }
                tokens.append(.op(op))
                tokens.append(.number(number))
            }
            return tokens
        }
    }

    // MARK: - Working it out (x and / before + and -)

    private static func evaluate(_ tokens: [Token]) -> Fraction? {
        guard case .number(let first) = tokens[0] else { return nil }
        var terms: [Fraction] = [first]
        var signs: [Character] = []

        var k = 1
        while k + 1 < tokens.count {
            guard case .op(let op) = tokens[k], case .number(let number) = tokens[k + 1] else { return nil }
            switch op {
            case "*":
                guard let last = terms.popLast(), let product = last.multiplying(number) else { return nil }
                terms.append(product)
            case "/":
                guard let last = terms.popLast(), let quotient = last.dividing(number) else { return nil }
                terms.append(quotient)
            default:
                signs.append(op)
                terms.append(number)
            }
            k += 2
        }

        var result = terms[0]
        for (index, sign) in signs.enumerated() {
            let term = terms[index + 1]
            guard let next = sign == "+" ? result.adding(term) : result.subtracting(term) else { return nil }
            result = next
        }
        return result
    }

    // MARK: - Writing the answer

    private static func format(_ value: Fraction, _ flags: Flags) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = .decimal

        if flags.money {
            let cents = (value.double * 100).rounded() / 100
            let isWhole = cents == cents.rounded()
            formatter.usesGroupingSeparator = true
            formatter.minimumFractionDigits = isWhole ? 0 : 2
            formatter.maximumFractionDigits = isWhole ? 0 : 2
            let amount = formatter.string(from: NSNumber(value: abs(cents))) ?? String(abs(cents))
            return (cents < 0 ? "-$" : "$") + amount
        }

        if value.d == 1 {
            formatter.usesGroupingSeparator = flags.commas
            formatter.maximumFractionDigits = 0
            return formatter.string(from: NSNumber(value: value.n)) ?? String(value.n)
        }

        if flags.fraction && !flags.decimal {
            let whole = value.n / value.d
            let remainder = abs(value.n % value.d)
            if whole == 0 { return "\(value.n)/\(value.d)" }
            return "\(whole) \(remainder)/\(value.d)"
        }

        formatter.usesGroupingSeparator = flags.commas
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 8
        return formatter.string(from: NSNumber(value: value.double)) ?? String(value.double)
    }
}
