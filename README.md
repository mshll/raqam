# Raqam

A Swift library that answers lines of text: arithmetic, units, money, dates, time zones and percentages, the way people type them.

```swift
import Raqam

let calculator = Calculator(customization: .standard)
calculator.calculate("20% off $80 plus 8% tax").stringValue   // $69.12
```

| Line | Answer |
|---|---|
| `3 km in miles` | 1.8641135767 mi |
| `2 cups of sugar in grams` | 400.0233902742 g |
| `$20 an hour for 8 hours` | $160.00 |
| `$500 at 7% a year for 10 years` | $983.58 |
| `$500 a month for 10 years at 7%` | $86,542.40 |
| `monthly payment on $200000 at 6% for 30 years` | $1,199.10 |
| `download 4 GB at 100 Mbps` | 5 min 20 s |
| `255 in hex` | 0xFF |
| `9am Tokyo time in London` | 12:00 AM |
| `end of the month` | March 31 |

It reads English, German, French, Spanish, Italian, Russian, Japanese, Korean and Simplified Chinese, each with its own number formats, unit names and phrases:

| Line | Answer |
|---|---|
| `500 € zu 7 % für 10 Jahre` | 983,58 € |
| `20 % de réduction sur 80 €` | 64,00 € |
| `100ユーロは何円` | ¥17,265 |
| `100元打8折` | ¥80.00 |

Arabic and Persian digits (`١٢٫٥ * ٢`) read in every region.

## Requirements

Swift 6, macOS 14 or iOS 17. No dependencies.

## Use

Add the package, then `import Raqam`.

**One line.** `Calculator.calculate(_:)` returns a `CalculationResult`: `stringValue` is the formatted answer, `evaluationResult` the typed value (a number, an amount with a unit, a date, a time span) and `parsedExpression` the tokens, for syntax highlighting. A line without an answer has an empty `stringValue`.

**A sheet.** `LineCollection` holds lines that refer to each other:

```swift
let sheet = LineCollection(multiLineText: "rent = $1200\nfood = $450\nrent + food", customization: .notepad)
sheet.evaluateAll()
sheet[2].result?.stringValue   // $1,650.00
```

**Language.** The words are English plus the language of the device (`Locale.current`). `EngineCustomization.setResourceLocaleOverride(_:)` picks another one for the whole process. The `locale` of a customization sets the number, date and money formats.

**Settings.** `EngineCustomization` sets the locale, the calendar, the clock, custom units and which kinds of line are read (`featureFlags`). `.standard` follows the user's locale, `.notepad` also reads `name = value`.

**Exchange rates.** The library ships stored rates and never fetches anything itself. `ECBCurrencyRateProvider` loads the European Central Bank's daily rates when you call `updateRates()`; for another source, implement `CurrencyRateProvider` and set `customization.currencyRateProvider`.

## Work on it

```sh
swift test
```

| Path | Holds |
|---|---|
| `Sources/Raqam/Lexer`, `Parser`, `Evaluator` | text to tokens, tokens to an expression, expression to a value |
| `Sources/Raqam/Units`, `Currency`, `Datetime`, `Places`, `Functions` | one kind of value or phrase each |
| `Sources/Raqam/Sheet` | lines that refer to each other |
| `Sources/Raqam/Resources/<language>` | words, unit names and phrases of a language |
| `Sources/Raqam/Resources/tables` | cities, rates, taxes, time zones, written by `Scripts/make-tables.py` |

To teach it a phrase, add it to `functions.json` of the language: `__percentage`, `__timespan` and other placeholders stand for values, any number stands for a number or an amount.

## Licence

Raqam is licensed under the [GNU Affero General Public License 3.0](LICENSE), with the attribution term in [NOTICE.md](NOTICE.md): an app that uses Raqam must be published with its source under the same licence and must credit Raqam. For use in an app with closed source, ask for a commercial licence.

The data comes from open sources, listed with their licences in [NOTICE.md](NOTICE.md).
