"""Adds CLDR's full unit names to every language's `units.json`: singular, plural and case forms, spelled-out prefixes, squares, cubes and
rates per second. Names already in a file keep their place, so names written by hand stay first."""

import json
import re

CLDR_UNITS = """
angle-revolution revolutions|angle-radian radians|angle-degree degrees|angle-arc-minute arcMinutes|angle-arc-second arcSeconds
area-square-kilometer squareKilometers|area-hectare hectares|area-square-meter squareMeters|area-square-centimeter squareCentimeters
area-square-mile squareMiles|area-acre acres|area-square-yard squareYards|area-square-foot squareFeet|area-square-inch squareInches
concentr-milligram-ofglucose-per-deciliter milligramsPerDeciliter|concentr-part-per-1e6 partsPerMillion|concentr-mole moles
consumption-liter-per-kilometer litersPerKilometer|consumption-liter-per-100-kilometer litersPer100Kilometers
consumption-mile-per-gallon milesPerGallon|consumption-mile-per-gallon-imperial milesPerImperialGallon
digital-petabyte petabytes|digital-terabyte terabytes|digital-terabit terabits|digital-gigabyte gigabytes|digital-gigabit gigabits
digital-megabyte megabytes|digital-megabit megabits|digital-kilobyte kilobytes|digital-kilobit kilobits|digital-byte bytes|digital-bit bits
duration-year years|duration-month months|duration-week weeks|duration-day days|duration-hour hours|duration-minute minutes
duration-second seconds|duration-millisecond milliseconds|duration-microsecond microseconds|duration-nanosecond nanoseconds|duration-night nights
electric-ampere amperes|electric-milliampere milliamperes|electric-ohm ohms|electric-volt volts|electric-coulomb coulombs|electric-farad farads
electric-henry henrys|electric-siemens siemens|magnetic-tesla teslas|magnetic-weber webers
energy-kilocalorie kilocalories|energy-calorie calories|energy-kilojoule kilojoules|energy-joule joules|energy-kilowatt-hour kilowattHours
force-pound-force poundsOfForce|force-poundal poundals|force-newton newtons
frequency-gigahertz gigahertz|frequency-megahertz megahertz|frequency-kilohertz kilohertz|frequency-hertz hertz
graphics-pixel pixel|graphics-pixel-per-inch ppi|graphics-dot-per-inch ppi
length-kilometer kilometers|length-meter meters|length-decimeter decimeters|length-centimeter centimeters|length-millimeter millimeters
length-micrometer micrometers|length-nanometer nanometers|length-picometer picometers|length-mile miles|length-yard yards|length-foot feet
length-inch inches|length-parsec parsecs|length-light-year lightyears|length-astronomical-unit astronomicalUnits|length-furlong furlongs
length-fathom fathoms|length-nautical-mile nauticalMiles|length-mile-scandinavian scandinavianMiles|light-lux lux
mass-tonne metricTons|mass-kilogram kilograms|mass-gram grams|mass-milligram milligrams|mass-microgram micrograms|mass-ton shortTons
mass-stone stones|mass-pound pounds|mass-ounce ounces|mass-ounce-troy ouncesTroy|mass-carat carats|mass-slug slugs
power-gigawatt gigawatts|power-megawatt megawatts|power-kilowatt kilowatts|power-watt watts|power-milliwatt milliwatts|power-horsepower horsepower
pressure-millimeter-ofhg millimetersOfMercury|pressure-pound-force-per-square-inch poundsForcePerSquareInch|pressure-inch-ofhg inchesOfMercury
pressure-bar bars|pressure-millibar millibars|pressure-atmosphere atmospheres|pressure-pascal pascals|pressure-hectopascal hectopascals
pressure-kilopascal kilopascals|pressure-megapascal megapascals
speed-kilometer-per-hour kilometersPerHour|speed-meter-per-second metersPerSecond|speed-mile-per-hour milesPerHour|speed-knot knots
temperature-celsius celsius|temperature-fahrenheit fahrenheit|temperature-kelvin kelvin
torque-pound-force-foot poundFeet|torque-newton-meter newtonMeters
acceleration-g-force gravity|acceleration-meter-per-square-second metersPerSecondSquared
volume-cubic-kilometer cubicKilometers|volume-cubic-meter cubicMeters|volume-cubic-centimeter cubicCentimeters|volume-cubic-mile cubicMiles
volume-cubic-yard cubicYards|volume-cubic-foot cubicFeet|volume-cubic-inch cubicInches|volume-megaliter megaliters
volume-liter liters|volume-deciliter deciliters|volume-centiliter centiliters|volume-milliliter milliliters|volume-cup-metric metricCups
volume-acre-foot acreFeet|volume-bushel bushels|volume-gallon gallons|volume-gallon-imperial imperialGallons|volume-quart quarts
volume-quart-imperial imperialQuarts|volume-pint pints|volume-pint-imperial imperialPints|volume-cup cups|volume-fluid-ounce fluidOunces
volume-fluid-ounce-imperial imperialFluidOunces|volume-tablespoon tablespoons|volume-teaspoon teaspoons|volume-barrel barrels
"""
CLDR_NAMES = dict(pair.split(" ") for pair in re.split(r"[|\n]", CLDR_UNITS.strip()))
IDENTIFIERS = {}
for source, unit in CLDR_NAMES.items():
    IDENTIFIERS.setdefault(unit, []).append(source)

PREFIXES = {
    "yotta": "10p24", "zetta": "10p21", "exa": "10p18", "peta": "10p15", "tera": "10p12", "giga": "10p9", "mega": "10p6", "kilo": "10p3",
    "hecto": "10p2", "deca": "10p1", "deci": "10p-1", "centi": "10p-2", "milli": "10p-3", "micro": "10p-6", "nano": "10p-9", "pico": "10p-12",
    "femto": "10p-15", "yobi": "1024p8", "zebi": "1024p7", "exbi": "1024p6", "pebi": "1024p5", "tebi": "1024p4", "gibi": "1024p3",
    "mebi": "1024p2", "kibi": "1024p1",
}
PREFIXED = {
    "newtons", "watts", "bytes", "bits", "hertz", "grams", "meters", "liters", "joules", "volts", "amperes", "ohms", "pascals", "farads",
    "henrys", "siemens", "teslas", "webers", "moles", "calories", "seconds",
}
DATA = {"bytes", "bits"}
LENGTHS = ["meters", "inches", "feet", "yards", "miles"]
POWERS = {"square": "power2", "cubic": "power3"}
SHORT_POWERS = {
    "en": {"square": ["square {0}", "sq {0}"], "cubic": ["cubic {0}", "cu {0}"]},
    "de": {"square": ["quadrat{0}", "q{0}"], "cubic": ["kubik{0}", "c{0}"]},
    "es": {"square": ["{0} cuadrados"], "cubic": ["{0} cúbicos", "{0} cubicos"]},
    "fr": {"square": ["{0} carrés", "{0} carré"], "cubic": ["{0} cubes", "{0} cube"]},
    "it": {"square": ["{0} quadrati", "{0} quadri", "{0}q"], "cubic": ["{0} cubi", "{0} cubici", "{0}c"]},
    "ru": {"square": ["кв {0}", "кв.{0}"], "cubic": ["куб {0}", "куб.{0}"]},
}
# `sq` and `q` read with a metre in it; `in cubi` and `ft q` are nobody's words.
SHORT_LENGTHS = {
    "en": {"kilometers": "km", "meters": "m", "centimeters": "cm", "millimeters": "mm", "inches": "in", "feet": "ft", "yards": "yd", "miles": "mi"},
    "ru": {"kilometers": "км", "meters": "м", "centimeters": "см", "millimeters": "мм"},
}
METRIC_LENGTHS = {"kilometers": "km", "meters": "m", "centimeters": "cm", "millimeters": "mm"}
LONGEST = 32
MONTHS = {"es": {"julio"}}


def patterns(entry):
    """{(count, case): pattern}, the nominative first."""
    forms = {}
    for key, pattern in entry.items():
        if match := re.fullmatch(r"(\w+)-count-(\w+)", key):
            case, count = match.groups()
            forms[(count, "nominative" if case == "unitPattern" else case)] = pattern
    return forms


def bare(pattern):
    """The name in `{0} name`, or None where the number stands inside the words (`時速 {0} キロメートル`)."""
    match = re.fullmatch(r"\{0\}\s*(\D.*)", pattern.replace("\u00a0", " ").replace("\u202f", " "))
    return match.group(1).strip().lower() if match else None


class Language:
    def __init__(self, language, units):
        self.language, self.long = language, units["long"]

    def forms(self, unit):
        """{(count, case): name} of a unit CLDR names, or of a prefix and a unit it names."""
        found = {}
        for source in IDENTIFIERS.get(unit, []):
            for key, pattern in patterns(self.long.get(source, {})).items():
                if name := bare(pattern):
                    found.setdefault(key, name)
        return found or self.prefixed(unit)

    def prefixed(self, unit):
        for prefix, source in PREFIXES.items():
            base = unit.removeprefix(prefix)
            if base != unit and base in PREFIXED and (pattern := self.long[source].get("unitPrefixPattern")):
                return {key: pattern.replace("{0}", name).lower() for key, name in self.forms(base).items()}
        return {}

    def gender(self, unit):
        base = next((unit.removeprefix(prefix) for prefix in PREFIXES if unit.startswith(prefix)), unit)
        return self.long.get(IDENTIFIERS.get(base, [""])[0], {}).get("gender", "")

    def powered(self, power, unit):
        """`square` and `millimeters`: the adjective agrees with the number, the gender and the case of the length."""
        table, gender, names = self.long[POWERS[power]], self.gender(unit), []
        for (count, case), name in self.forms(unit).items():
            stem = "compoundUnitPattern1"
            ending = "" if case == "nominative" else f"-case-{case}"
            keys = [f"{stem}-gender-{gender}-count-{count}{ending}", f"{stem}-count-{count}{ending}", f"{stem}-gender-{gender}-count-{count}", f"{stem}-count-{count}", stem]
            names.append(next(table[key] for key in keys if key in table).replace("{0}", name).lower())
        return names

    def per_second(self, unit):
        pattern = self.long["duration-second"].get("perUnitPattern")
        return [pattern.replace("{0}", name).lower() for name in self.forms(unit).values()] if pattern else []

    def watt_hours(self, unit):
        prefix = unit.removesuffix("wattHours")
        pattern = self.long[PREFIXES[prefix]].get("unitPrefixPattern") if prefix else "{0}"
        kilo = self.long["10p3"]["unitPrefixPattern"].replace("{0}", "").lower()
        return [pattern.replace("{0}", name.removeprefix(kilo)).lower() for name in self.forms("kilowattHours").values() if name.startswith(kilo)]


def short_powers(language, power, unit):
    symbol = (SHORT_LENGTHS.get(language) or METRIC_LENGTHS).get(unit)
    return [pattern.replace("{0}", symbol) for pattern in SHORT_POWERS.get(language, {}).get(power, [])] if symbol else []


def identifiers():
    """Every unit named here, with the names each language gives it."""
    plain = list(IDENTIFIERS) + [prefix + unit for unit in sorted(PREFIXED) for prefix in PREFIXES]
    for unit in dict.fromkeys(plain):
        yield unit, lambda words, unit=unit: list(words.forms(unit).values())
    for unit in sorted(DATA) + [prefix + unit for unit in sorted(DATA) for prefix in PREFIXES]:
        yield f"{unit}PerSecond", lambda words, unit=unit: words.per_second(unit)
    yield "feetPerSecond", lambda words: words.per_second("feet")
    yield "revolutionsPerSecond", lambda words: words.per_second("revolutions")
    for prefix in ("", "kilo", "mega", "giga", "tera"):
        yield f"{prefix}wattHours", lambda words, unit=f"{prefix}wattHours": words.watt_hours(unit)
    for power in POWERS:
        for unit in [prefix + "meters" for prefix in PREFIXES] + LENGTHS:
            title = power + unit[0].upper() + unit[1:]
            yield title, lambda words, power=power, unit=unit: words.powered(power, unit) + short_powers(words.language, power, unit)


# Longer names, such as `平方デカメートル`, get no question forms: each one costs startup time.
SPOKEN = 8
CALENDAR_UNITS = {"days", "weeks", "months", "years", "hours", "minutes"}


def with_question_words(language, unit, names):
    """`多少` and `何` are not cut off a unit, and in Japanese neither are the particles between a symbol and its target: `5 km は何マイル`."""
    local = [name for name in names if not name.isascii() and name[0] not in "多几何はまあ"]
    if language == "zh-Hans":
        return names + [f"多少{name}" for name in local] + [f"几{name}" for name in local if len(name) <= 3 and name[0] not in "几个"]
    if language == "ja":
        patterns = ("何{}", "は何{}", "は何{}ですか", "を{}に") + (("あと何{}",) if unit in CALENDAR_UNITS else ())
        return names + [pattern.format(name) for name in local if name[0] != "を" and len(name) <= SPOKEN for pattern in patterns]
    return names


def spellings(name):
    """`kilowatt-hour` is also `kilowatt hour`, and counted Russian grams and bytes are `граммов` and `байтов` in speech."""
    return [name] + ([name.replace("-", " ")] if "-" in name else []) + ([name.replace(".", "")] if ". " in name else []) + ([name + "ов"] if re.search("(грамм|байт|бит|ампер|вольт|ватт|герц)$", name) else [])


def add_names(language, units, entries, english, known, taken):
    """`entries` with CLDR's names after its own. A name that another unit or `taken` has stays with it."""
    words = Language(language, units)
    taken = taken | MONTHS.get(language, set())
    by_unit = {entry["unit"]: entry for entry in entries}
    owners = {name: entry["unit"] for entry in entries for name in [entry["symbol"], *entry["names"]]}
    for unit, names in identifiers():
        if unit not in known:
            continue
        fresh = [spelling for name in names(words) for spelling in spellings(name)]
        entry = by_unit.get(unit) or {"unit": unit, "symbol": english.get(unit, unit), "names": []}
        for name in with_question_words(language, unit, entry["names"] + fresh):
            if len(name) <= LONGEST and len(name) > 1 and name not in owners and name not in taken:
                owners[name] = unit
                entry["names"].append(name)
        if entry["names"] and unit not in by_unit:
            by_unit[unit] = entry
            # The last unit with a symbol owns it, so a second `MPG` goes in front.
            entries.insert(0 if entry["symbol"] in owners else len(entries), entry)
    return entries
