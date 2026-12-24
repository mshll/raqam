import Foundation

/// Pitches and MIDI numbers: f = 440 × 2^((n − 69)/12) Hz, n = round(69 + 12 log2(f / 440)); C4 = 60.
enum Music {
    private static let names: [(Pitch.NoteName, Pitch.NoteModifier?)] = [
        (.C, nil), (.C, .sharp), (.D, nil), (.D, .sharp), (.E, nil), (.F, nil), (.F, .sharp), (.G, nil), (.G, .sharp), (.A, nil), (.A, .sharp), (.B, nil),
    ]
    private static let offsets: [Character: (Pitch.NoteName, Int)] = ["C": (.C, 0), "D": (.D, 2), "E": (.E, 4), "F": (.F, 5), "G": (.G, 7), "A": (.A, 9), "B": (.B, 11)]

    /// `A4`, `C#4`, `Bb3`: a capital note, an optional `#` or `b`, one octave digit.
    static func pitch(_ text: String) -> Pitch? {
        guard let first = text.first, let (note, _) = offsets[first] else { return nil }
        let characters = Array(text)
        guard (2...3).contains(characters.count), let octave = characters.last?.wholeNumberValue, characters.last?.isASCII == true else { return nil }
        let modifier: Pitch.NoteModifier? = characters.count == 3 ? (characters[1] == "#" ? .sharp : characters[1] == "b" ? .flat : nil) : nil
        guard characters.count == 2 || modifier != nil else { return nil }
        return Pitch(note: note, modifier: modifier, octave: octave)
    }

    static func pitch(midi number: Int) -> Pitch {
        let (note, modifier) = names[((number % 12) + 12) % 12]
        return Pitch(note: note, modifier: modifier, octave: Int((Double(number) / 12).rounded(.down)) - 1)
    }

    static func midi(_ pitch: Pitch) -> Int {
        let offset = offsets.values.first { $0.0 == pitch.note }!.1
        return (pitch.octave + 1) * 12 + offset + (pitch.modifier == .sharp ? 1 : pitch.modifier == .flat ? -1 : 0)
    }

    /// A frequency names a MIDI number from 26 Hz up to 127 (`25.99 Hz`, `0 Hz` and `12912 Hz` name none).
    static func midi(hertz: Decimal) -> Int? {
        guard hertz >= 26 else { return nil }
        let number = (69 + 12 * log2(hertz.parsedDouble / 440)).rounded()
        return number <= 127 ? Int(number) : nil
    }

    static func frequency(_ pitch: Pitch) -> UnitExpression {
        UnitExpression(value: Decimal(finite: 440 * pow(2, Double(midi(pitch) - 69) / 12)), unit: UnitIdentifier.hertz.unit)
    }

    static func notation(_ pitch: Pitch) -> String {
        "\(pitch.note)" + (pitch.modifier == .sharp ? "#" : pitch.modifier == .flat ? "b" : "") + "\(pitch.octave)"
    }

    /// A frequency gives its nearest note, a number is a MIDI number.
    static func midi(_ value: EvaluationResult) -> Int? {
        switch value {
        case .pitch(let pitch): midi(pitch)
        case .unitExpression(let expression) where expression.unit.unitType == .frequency:
            midi(hertz: UnitConversion.value(expression.value, from: expression.unit, to: UnitIdentifier.hertz.unit))
        default: CurrencyArithmetic.isNumber(value) ? value.decimalValue?.roundedInt : nil
        }
    }
}

/// Degrees, minutes and seconds: the whole part toward zero, then sixtieths of the rest, twice. Each part has the sign of the amount, so
/// -0.5° is 0, -30 and 0, shown as `-0° 30′ 0″`. Durations give hours, an overflowed one 0h 0m 0s (`5 hours * 1e400 in hms`); degrees give
/// hours at four minutes a degree (`2 in hms` = 0h 8m 0s). Other amounts are a mismatch (`5 km in dms`), or Error: ∞ when overflowed
/// (`2h15m / 1e400 in hms`).
enum Sexagesimal {
    static func dms(_ value: EvaluationResult, representation: DegreesMinutesSeconds.Representation, now: Date = Date(timeIntervalSinceReferenceDate: 0)) -> EvaluationResult? {
        let degrees: Decimal
        switch value {
        case .unitExpression(let expression) where representation == .hours && expression.unit.unitType == .duration:
            return parts(hours(expression, now: now), representation)
        case .unitExpression(let expression) where expression.unit.unitType == .angle:
            degrees = UnitConversion.value(expression.value, from: expression.unit, to: UnitIdentifier.degrees.unit)
        case .unitExpression(let expression):
            return .error(expression.value.isNaN ? .Infinity : .UnitMismatch)
        case .degreesMinutesSeconds(let dms) where representation == .degrees:
            return value.dmsValue.map { _ in .degreesMinutesSeconds(dms) }
        case .degreesMinutesSeconds(let dms):
            degrees = Sexagesimal.degrees(dms).value
        default:
            guard CurrencyArithmetic.isNumber(value), let number = value.decimalValue else { return nil }
            degrees = number
        }
        guard representation == .hours else { return parts(degrees, representation) }
        return signed(degrees, representation) { parts(whole: ($0 * 4 / 60).rounded(0, .down), seconds: $0 * 240) }
    }

    /// A duration's hours. A value past Int64 is 0 (`2^63 seconds in hms`); a fraction of seconds, minutes, hours or days goes
    /// through dates, to the millisecond (`1/3 days in hms` = 8h 0m 0s, `90.0005 seconds in hms` = 0h 1m 30s), while weeks and
    /// longer convert directly (`1/3 weeks in hms` = 55h 59m 60s).
    private static func hours(_ expression: UnitExpression, now: Date) -> Decimal {
        let value = expression.value
        guard !value.isNaN, (-Self.limit..<Self.limit).contains(value.parsedDouble) else { return 0 }
        guard !value.isInteger, splitUnits.contains(expression.unit.identifier) else { return UnitConversion.value(value, from: expression.unit, to: UnitIdentifier.hours.unit) }
        let seconds = UnitConversion.value(value, from: expression.unit, to: UnitIdentifier.seconds.unit)
        return Timespans.seconds(Timespans.split(seconds, [.second], now: now)) / 3600
    }

    private static let limit = 9_223_372_036_854_775_808.0
    private static let splitUnits: Set<UnitIdentifier> = [.seconds, .minutes, .hours, .days]

    private static func parts(_ amount: Decimal, _ representation: DegreesMinutesSeconds.Representation) -> EvaluationResult {
        signed(amount, representation) { parts(whole: $0.rounded(0, .down), seconds: $0 * 3600) }
    }

    private static func parts(whole: Decimal, seconds: Decimal) -> (Decimal, Decimal, Decimal) {
        let rest = seconds - whole * 3600
        let minutes = (rest / 60).rounded(0, .down)
        return (whole, minutes, rest - minutes * 60)
    }

    /// The parts of the amount without its sign, each given the sign back.
    static func signed(_ amount: Decimal, _ representation: DegreesMinutesSeconds.Representation, _ split: (Decimal) -> (Decimal, Decimal, Decimal)) -> EvaluationResult {
        let isNegative = !amount.isNaN && amount < 0
        let (whole, minutes, seconds) = split(isNegative ? -amount : amount)
        let sign = { (part: Decimal) in isNegative ? -part : part }
        return .degreesMinutesSeconds(DegreesMinutesSeconds(degrees: sign(whole), minutes: sign(minutes), seconds: sign(seconds), cardinalDirection: nil, representation: representation))
    }
}

extension ConverterHandler {
    /// A pitch exists for MIDI numbers 21 to 127 only (`20 in pitch` and `1 Hz in pitch` are none).
    static var notations: [ConverterHandler] {
        [
            ConverterHandler(identifier: .toPitch) { value, _, customization in Music.midi(value).map { (21...127).contains($0) ? .pitch(Music.pitch(midi: $0)) : EvaluationResult.none } },
            ConverterHandler(identifier: .toMIDI) { value, _, customization in Music.midi(value).map { .decimal(Decimal($0)) } },
            ConverterHandler(identifier: .toDMS) { value, _, customization in Sexagesimal.dms(value, representation: .degrees, now: customization.clock()) },
            ConverterHandler(identifier: .toHMS) { value, _, customization in Sexagesimal.dms(value, representation: .hours, now: customization.clock()) },
            ConverterHandler(identifier: .feetAndInches) { value, _, customization in compound(value, .feet) },
            ConverterHandler(identifier: .poundsAndOunces) { value, _, customization in compound(value, .pounds) },
            ConverterHandler(identifier: .stonesAndPounds) { value, _, customization in compound(value, .stones) },
            ConverterHandler(identifier: .castToUnit) { value, token, customization in
                guard let unit = token.children.firstMap({ $0.type == .unit ? $0.value?.unitValue : nil }), let number = value.decimalValue else { return nil }
                return .unitExpression(UnitExpression(value: number, unit: unit))
            },
        ]
    }

    /// `in feet and inches`, `in lb oz`: the amount in the major unit, shown in parts.
    private static func compound(_ value: EvaluationResult, _ major: UnitIdentifier) -> EvaluationResult? {
        guard case .unitExpression = value else { return CurrencyArithmetic.isNumber(value) ? value : nil }
        guard case .unitExpression(let amount)? = converted(value, to: major.unit) else { return EvaluationResult.none }
        return .unitExpression(UnitExpression(value: amount.value, unit: amount.unit, prefersCompoundUnitFormatting: true))
    }
}

extension ParseContext {
    /// A note name before a converter is a pitch (`A4 in Hz`, `C#4 in midi`); elsewhere it stays a word (`A4 + 2`), but a
    /// preserved parse keeps every pitch (`A4 + 2` is none, `5A3` = A3).
    /// Only a number, a converter symbol or a two-part word or cluster changes anything in other parses.
    func pitches(_ tokens: [Token]) -> [Token] {
        guard preservesAllTokenTypes || Self.mayHoldPitches(tokens) else { return tokens }
        let tokens = tokens.splicing { index, token in
            let next = tokens[(index + 1)...].first(where: { !$0.isWhitespace })
            return splittingGluedWords(token, after: index > 0 ? tokens[index - 1] : nil, beforeConverter: next?.type == .converterSymbol,
                                       beforePer: next?.is(.operator, .divisionOperator) == true && next?.stringValue.lowercased() == "per")
        }
        return tokens.replacing { index, token in
            guard [.wordComment, .unidentified].contains(token.type), let pitch = Music.pitch(token.stringValue),
                  preservesAllTokenTypes || tokens[(index + 1)...].first(where: { !$0.isWhitespace })?.type == .converterSymbol else { return nil }
            return source.token(.pitch, spanning: [token], keepChildren: false, metadata: TokenMetadata(value: .pitch(pitch)))
        }
    }

    private static func mayHoldPitches(_ tokens: [Token]) -> Bool {
        tokens.contains { token in
            switch token.type {
            case .number, .converterSymbol: true
            case .wordComment, .numberCluster: token.children.count == 2
            default: false
            }
        }
    }

    /// A note glued after a number, or `times` before `per`, is a word beside the number (`5A3` = 5, `5.5A3` = 5.5, `3times per week`
    /// = 3/week), and before a converter the note is a pitch (`5A3 in Hz` = 220 Hz).
    private func splittingGluedWords(_ token: Token, after previous: Token?, beforeConverter: Bool, beforePer: Bool) -> [Token]? {
        let isWord = { (text: String) in Music.pitch(text) != nil || beforePer && text.lowercased() == "times" }
        if token.type == .wordComment, token.children.isEmpty, isWord(token.stringValue), let previous, previous.is(.number, .decimalNumber),
           previous.range.upperBound == token.range.location, !beforeConverter {
            return [token.retyped(.unidentified, .notSpecified)]
        }
        guard [.wordComment, .numberCluster].contains(token.type), token.children.count == 2, let rest = token.children.last, isWord(rest.stringValue),
              let number = number(token.children[0].stringValue, at: token.children[0].range.location) else { return nil }
        return [number, rest.retyped(beforeConverter ? .wordComment : .unidentified, .notSpecified)]
    }

    /// Degree, minute and second amounts in a row are one angle: `45°30′15″`, `45° 30' 15"` (`'` and `"` read as minutes
    /// and seconds here). A sign before the degrees is the whole angle's (`-12° 30′ 0″ in degrees` = -12.5°).
    func sexagesimals(_ tokens: [Token]) -> [Token] {
        let parts: [Set<UnitIdentifier>] = [[.degrees], [.arcMinutes, .feet], [.arcSeconds, .inches]]
        var result = TokenRewrite(tokens)
        var index = 0
        while index < tokens.count {
            var values: [Decimal] = []
            var end = index
            for (position, units) in parts.enumerated() {
                var next = position == 0 ? index : end + 1
                if position > 0 { while next < tokens.count, tokens[next].isWhitespace { next += 1 } }
                guard next < tokens.count, tokens[next].type == .unitExpression, let amount = tokens[next].value?.unitExpressionValue,
                      units.contains(amount.unit.identifier), tokens[next].children.first?.type == .number else { break }
                values.append(amount.value)
                end = next
            }
            guard values.count == 3 else {
                result.keep(index)
                index += 1
                continue
            }
            if values[0] < 0 { values = [values[0], -values[1], -values[2]] }
            let dms = DegreesMinutesSeconds(degrees: values[0], minutes: values[1], seconds: values[2], cardinalDirection: nil, representation: .degrees)
            result.append(source.token(.degreesMinutesSeconds, spanning: Array(tokens[index...end]), metadata: TokenMetadata(value: .degreesMinutesSeconds(dms))))
            index = end + 1
        }
        return result.tokens
    }
}

extension Sexagesimal {
    static func degrees(_ dms: DegreesMinutesSeconds) -> UnitExpression {
        UnitExpression(value: dms.degrees + dms.minutes / 60 + dms.seconds / 3600, unit: UnitIdentifier.degrees.unit)
    }
}
