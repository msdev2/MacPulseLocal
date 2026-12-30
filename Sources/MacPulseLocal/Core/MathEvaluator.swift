import Foundation

enum MathEvaluator {
    // Accept a narrow arithmetic grammar, including common speech spellings.
    // Any extra words leave the request to the general intent router.
    static func spokenExpression(_ input: String) -> String? {
        let numbers: [String: Int] = [
            "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
            "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
            "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
            "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40,
            "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90, "hundred": 100,
            "shunya": 0, "ek": 1, "do": 2, "teen": 3, "char": 4, "paanch": 5, "panch": 5,
            "chhe": 6, "saat": 7, "aath": 8, "nau": 9, "das": 10, "gyarah": 11,
            "barah": 12, "terah": 13, "chaudah": 14, "pandrah": 15, "pandra": 15,
            "solah": 16, "satrah": 17, "atharah": 18, "unnees": 19, "bees": 20,
            "शून्य": 0, "जीरो": 0, "एक": 1, "दो": 2, "तीन": 3, "चार": 4,
            "पांच": 5, "पाँच": 5, "पाज": 5, "पांचों": 5, "छह": 6, "छः": 6,
            "सात": 7, "आठ": 8, "नौ": 9, "दस": 10, "ग्यारह": 11, "बारह": 12,
            "तेरह": 13, "चौदह": 14, "पंद्रह": 15, "पन्द्रह": 15, "पन्द्रा": 15, "पंद्रा": 15,
            "पंद्र": 15, "पन्दरा": 15, "सोलह": 16, "सत्रह": 17, "अठारह": 18,
            "उन्नीस": 19, "बीस": 20, "तीस": 30, "चालीस": 40, "पचास": 50,
            "साठ": 60, "सत्तर": 70, "अस्सी": 80, "नब्बे": 90, "सौ": 100
        ]
        let operations: [String: String] = [
            "*": "*", "×": "*", "x": "*", "multiply": "*", "multiplied": "*", "times": "*",
            "मल्टिप्लाई": "*", "मल्टीप्लाई": "*", "मल्टिप्लाइ": "*", "मल्टीप्लाइ": "*", "गुणा": "*", "गुना": "*",
            "+": "+", "plus": "+", "add": "+", "added": "+", "प्लस": "+", "जोड़": "+", "जोड": "+", "जमा": "+",
            "-": "-", "−": "-", "minus": "-", "subtract": "-", "माइनस": "-", "घटा": "-", "घटाओ": "-",
            "/": "/", "÷": "/", "divide": "/", "divided": "/", "डिवाइड": "/", "भाग": "/"
        ]
        let filler: Set<String> = ["ko", "se", "ka", "aur", "yadi", "agar", "to", "kitna", "kitne",
            "hoga", "aayega", "karo", "karenge", "karein", "kar", "hai", "is", "what", "result",
            "of", "by", "and", "the", "with", "from", "please", "equals", "equal",
            "को", "से", "का", "और", "यदि", "अगर", "एडी", "एदि", "तो", "कितना", "कितने",
            "होगा", "आएगा", "आएंगे", "होता", "होते", "होती", "करेंगे", "करें", "करो", "कर", "है", "हैं", "में", "बराबर"]
        guard let regex = try? NSRegularExpression(pattern: #"[\p{L}\p{M}]+|[\p{N}]+(?:\.[\p{N}]+)?|[+*/−×÷-]"#) else { return nil }
        let lower = input.lowercased()
        let tokens = regex.matches(in: lower, range: NSRange(lower.startIndex..., in: lower))
            .compactMap { Range($0.range, in: lower).map { String(lower[$0]) } }
        var values: [String] = []
        var ops: [String] = []
        var conjunction = false
        for token in tokens {
            if let op = operations[token] { ops.append(op) }
            else if let n = numbers[token] { values.append(String(n)) }
            else if token.allSatisfy({ $0.isNumber || $0 == "." }) {
                let ascii = token.map { $0.wholeNumberValue.map(String.init) ?? String($0) }.joined()
                guard let n = Double(ascii), n.isFinite else { return nil }
                values.append(ascii)
            } else if filler.contains(token) {
                if ["aur", "और", "and"].contains(token) { conjunction = true }
            } else { return nil }
        }
        if ops.isEmpty && conjunction { ops = ["+"] }
        guard values.count == 2, ops.count == 1 else { return nil }
        if (tokens.contains("subtract") || tokens.contains("घटाओ")) && tokens.contains("from") {
            values.reverse()
        }
        let expression = values[0] + ops[0] + values[1]
        return evaluate(expression) == nil ? nil : expression
    }

    static func evaluate(_ input: String) -> Double? {
        let text = input.lowercased().replacingOccurrences(of: " ", with: "")
        let pattern = #"^([0-9]+(?:\.[0-9]+)?)\+([0-9]+(?:\.[0-9]+)?)%gst-([0-9]+(?:\.[0-9]+)?)%discount$"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) {
            let values = (1...3).compactMap { Range(match.range(at: $0), in: text).flatMap { Double(text[$0]) } }
            if values.count == 3 { return values[0] * (1 + values[1] / 100) * (1 - values[2] / 100) }
        }
        var parser = Parser(chars: Array(text))
        guard let value = parser.expression(), parser.index == parser.chars.count, value.isFinite else { return nil }
        return value
    }

    private struct Parser {
        let chars: [Character]
        var index = 0
        mutating func consume(_ c: Character) -> Bool {
            guard index < chars.count, chars[index] == c else { return false }
            index += 1
            return true
        }
        mutating func expression() -> Double? {
            guard var value = term() else { return nil }
            while true {
                if consume("+") { guard let n = term() else { return nil }; value += n }
                else if consume("-") { guard let n = term() else { return nil }; value -= n }
                else { return value }
            }
        }
        mutating func term() -> Double? {
            guard var value = factor() else { return nil }
            while true {
                if consume("*") { guard let n = factor() else { return nil }; value *= n }
                else if consume("/") { guard let n = factor(), n != 0 else { return nil }; value /= n }
                else { return value }
            }
        }
        mutating func factor() -> Double? {
            if consume("-") { return factor().map { -$0 } }
            var value: Double
            if consume("(") {
                guard let n = expression(), consume(")") else { return nil }
                value = n
            } else {
                let start = index
                while index < chars.count && (chars[index].isNumber || chars[index] == ".") { index += 1 }
                guard let n = Double(String(chars[start..<index])) else { return nil }
                value = n
            }
            return consume("%") ? value / 100 : value
        }
    }
}
