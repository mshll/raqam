import Foundation

// Every non-currency UnitIdentifier.
extension UnitDefinition {
    static let table: [UnitDefinition] = [
        UnitDefinition(.degrees, "°", "1", base: .degrees, type: .angle, longFormName: "degrees"),
        UnitDefinition(.arcMinutes, "′", "0.016666666666666666666666666666666666666", base: .degrees, type: .angle, mother: .arcSeconds, longFormName: "arc minutes"),
        UnitDefinition(.arcSeconds, "″", "0.0002777777777777777777777777777777777777", base: .degrees, type: .angle, longFormName: "arc seconds"),
        UnitDefinition(.radians, "rad", "57.29577951308232087679815481410516822", base: .degrees, type: .angle, longFormName: "radians"),
        UnitDefinition(.gradians, "grad", "0.9", base: .degrees, type: .angle),
        UnitDefinition(.revolutions, "rev", "360", base: .degrees, type: .angle, longFormName: "revolutions"),
        UnitDefinition(.squareMegameters, "Mm²", "1000000000000", base: .squareMeters, type: .area, mother: .squareMeters),
        UnitDefinition(.squareKilometers, "km²", "1000000", base: .squareMeters, type: .area, mother: .squareMeters, longFormName: "square kilometers"),
        UnitDefinition(.squareMeters, "m²", "1", base: .squareMeters, type: .area, longFormName: "square meters"),
        UnitDefinition(.squareCentimeters, "cm²", "0.0001", base: .squareMeters, type: .area, longFormName: "square centimeters"),
        UnitDefinition(.squareDecimeters, "dm²", "0.01", base: .squareMeters, type: .area, longFormName: "square decimeters"),
        UnitDefinition(.squareMillimeters, "mm²", "0.000001", base: .squareMeters, type: .area, mother: .squareMeters, longFormName: "square millimeters"),
        UnitDefinition(.squareMicrometers, "µm²", "0.000000000001", base: .squareMeters, type: .area, mother: .squareMeters, longFormName: "square micrometers"),
        UnitDefinition(.squareNanometers, "nm²", "0.000000000000000001", base: .squareMeters, type: .area, mother: .squareMeters, longFormName: "square nanometers"),
        UnitDefinition(.squareInches, "in²", "0.00064516", base: .squareMeters, type: .area, mother: .squareFeet, longFormName: "square inches"),
        UnitDefinition(.squareFeet, "ft²", "0.09290304", base: .squareMeters, type: .area, longFormName: "square foot"),
        UnitDefinition(.squareYards, "yd²", "0.83612736", base: .squareMeters, type: .area, mother: .squareFeet, longFormName: "square yards"),
        UnitDefinition(.squareMiles, "mi²", "2589988.110336", base: .squareMeters, type: .area, mother: .squareFeet, longFormName: "square miles"),
        UnitDefinition(.acres, "ac", "4046.8564224", base: .squareMeters, type: .area, longFormName: "acres"),
        UnitDefinition(.ares, "ares", "100", base: .squareMeters, type: .area, longFormName: "ares"),
        UnitDefinition(.hectares, "ha", "10000", base: .squareMeters, type: .area, longFormName: "hectares"),
        UnitDefinition(.litersPerKilometer, "L/km", "1", base: .litersPerKilometer, type: .fuelConsumption),
        UnitDefinition(.litersPer100Kilometers, "L/100km", "0.01", base: .litersPerKilometer, type: .fuelConsumption, longFormName: "liters per 100 kilometers"),
        UnitDefinition(.milesPerImperialGallon, "MPG", "0.354006", base: .kilometersPerLiter, type: .fuelEconomy),
        UnitDefinition(.milesPerGallon, "MPG", "0.425143707", base: .kilometersPerLiter, type: .fuelEconomy, longFormName: "mpg"),
        UnitDefinition(.gramsPerLiter, "g/L", "1", base: .gramsPerLiter, type: .concentrationMass),
        UnitDefinition(.kilometersPerLiter, "km/L", "1", base: .kilometersPerLiter, type: .fuelEconomy, longFormName: "km/L"),
        UnitDefinition(.seconds, "s", "1", base: .seconds, type: .duration, longFormName: "seconds"),
        UnitDefinition(.minutes, "min", "60", base: .seconds, type: .duration, mother: .seconds, longFormName: "minutes"),
        UnitDefinition(.hours, "hr", "3600", base: .seconds, type: .duration, mother: .seconds, longFormName: "hours"),
        UnitDefinition(.days, "day", "86400", base: .seconds, type: .duration, mother: .seconds, longFormName: "days"),
        UnitDefinition(.weekdays, "workday", "120960", base: .seconds, type: .duration, mother: .seconds, longFormName: "business days"),
        UnitDefinition(.workhours, "workhour", "3600", base: .seconds, type: .duration, longFormName: "business hours"),
        UnitDefinition(.nights, "night", "86400", base: .seconds, type: .duration, mother: .seconds, longFormName: "nights"),
        UnitDefinition(.weeks, "week", "604800", base: .seconds, type: .duration, mother: .seconds, longFormName: "weeks"),
        UnitDefinition(.months, "month", "2629746", base: .seconds, type: .duration, mother: .seconds, longFormName: "months"),
        UnitDefinition(.years, "year", "31556952", base: .seconds, type: .duration, mother: .seconds, longFormName: "years"),
        UnitDefinition(.picoseconds, "picosecond", "0.000000000001", base: .seconds, type: .duration, mother: .seconds, longFormName: "picoseconds"),
        UnitDefinition(.nanoseconds, "ns", "0.000000001", base: .seconds, type: .duration, mother: .seconds, longFormName: "nanoseconds"),
        UnitDefinition(.microseconds, "µs", "0.000001", base: .seconds, type: .duration, mother: .seconds, longFormName: "microseconds"),
        UnitDefinition(.milliseconds, "ms", "0.001", base: .seconds, type: .duration, mother: .seconds, longFormName: "milliseconds"),
        UnitDefinition(.joules, "J", "1", base: .joules, type: .energy, longFormName: "joules"),
        UnitDefinition(.kilojoules, "kJ", "1000", base: .joules, type: .energy, mother: .joules, longFormName: "kilojoules"),
        UnitDefinition(.megajoules, "MJ", "1000000", base: .joules, type: .energy, mother: .joules, longFormName: "megajoules"),
        UnitDefinition(.gigajoules, "GJ", "1000000000", base: .joules, type: .energy, mother: .joules, longFormName: "gigajoules"),
        UnitDefinition(.kilocalories, "kCal", "4184", base: .joules, type: .energy, mother: .calories, longFormName: "kilocalories"),
        UnitDefinition(.calories, "cal", "4.184", base: .joules, type: .energy, longFormName: "calories"),
        UnitDefinition(.britishThermalUnits, "BTU", "1055.05585262", base: .joules, type: .energy, mother: .joules, longFormName: "british thermal units"),
        UnitDefinition(.wattSeconds, "W s", "1", base: .joules, type: .energy, longFormName: "watt seconds"),
        UnitDefinition(.wattMinutes, "W m", "60", base: .joules, type: .energy, mother: .wattSeconds, longFormName: "watt minutes"),
        UnitDefinition(.wattHours, "Wh", "3600", base: .joules, type: .energy, mother: .wattSeconds, longFormName: "watt hours"),
        UnitDefinition(.kilowattHours, "kWh", "3600000", base: .joules, type: .energy, mother: .wattSeconds, longFormName: "kilowatt hours"),
        UnitDefinition(.megawattHours, "MWh", "3600000000", base: .joules, type: .energy, mother: .wattSeconds, longFormName: "megawatt hours"),
        UnitDefinition(.gigawattHours, "GWh", "3600000000000", base: .joules, type: .energy, mother: .wattSeconds, longFormName: "gigawatt hours"),
        UnitDefinition(.terawattHours, "TWh", "3600000000000000", base: .joules, type: .energy, mother: .wattSeconds, longFormName: "terawatt hours"),
        UnitDefinition(.terahertz, "THz", "1000000000000", base: .hertz, type: .frequency, mother: .hertz, longFormName: "terahertz"),
        UnitDefinition(.gigahertz, "GHz", "1000000000", base: .hertz, type: .frequency, mother: .hertz, longFormName: "gigahertz"),
        UnitDefinition(.megahertz, "MHz", "1000000", base: .hertz, type: .frequency, mother: .hertz, longFormName: "megahertz"),
        UnitDefinition(.kilohertz, "kHz", "1000", base: .hertz, type: .frequency, mother: .hertz, longFormName: "kilohertz"),
        UnitDefinition(.hertz, "Hz", "1", base: .hertz, type: .frequency, longFormName: "hertz"),
        UnitDefinition(.millihertz, "mHz", "0.001", base: .hertz, type: .frequency, mother: .hertz, longFormName: "millihertz"),
        UnitDefinition(.microhertz, "µHz", "0.000001", base: .hertz, type: .frequency, mother: .hertz, longFormName: "microhertz"),
        UnitDefinition(.nanohertz, "nHz", "0.000000001", base: .hertz, type: .frequency, mother: .hertz, longFormName: "nanohertz"),
        UnitDefinition(.framesPerSecond, "fps", "1", base: .framesPerSecond, type: .frameRate, mother: .hertz, longFormName: "fps"),
        UnitDefinition(.radiansPerSecond, "rad/s", "1", base: .radiansPerSecond, type: .angularVelocity, longFormName: "radians per second"),
        UnitDefinition(.revolutionsPerSecond, "rps", "6.283185307179586", base: .radiansPerSecond, type: .angularVelocity, longFormName: "revolutions per second"),
        UnitDefinition(.revolutionsPerMinute, "rpm", "0.10471975511966", base: .radiansPerSecond, type: .angularVelocity, longFormName: "revolutions per minute"),
        UnitDefinition(.megameters, "Mm", "1000000", base: .meters, type: .length, mother: .meters),
        UnitDefinition(.hectokilometers, "hkm", "100000", base: .meters, type: .length, mother: .meters),
        UnitDefinition(.kilometers, "km", "1000", base: .meters, type: .length, mother: .meters, longFormName: "kilometers"),
        UnitDefinition(.hectometers, "hm", "100", base: .meters, type: .length, mother: .meters),
        UnitDefinition(.decameters, "dam", "10", base: .meters, type: .length, mother: .meters),
        UnitDefinition(.meters, "m", "1", base: .meters, type: .length, longFormName: "meters"),
        UnitDefinition(.decimeters, "dm", "0.1", base: .meters, type: .length, mother: .meters, longFormName: "decimeters"),
        UnitDefinition(.centimeters, "cm", "0.01", base: .meters, type: .length, mother: .meters, longFormName: "centimeters"),
        UnitDefinition(.millimeters, "mm", "0.001", base: .meters, type: .length, mother: .meters, longFormName: "millimetres"),
        UnitDefinition(.micrometers, "µm", "0.000001", base: .meters, type: .length, mother: .meters, longFormName: "micrometres"),
        UnitDefinition(.nanometers, "nm", "0.000000001", base: .meters, type: .length, mother: .meters, longFormName: "nanometers"),
        UnitDefinition(.picometers, "pm", "0.000000000001", base: .meters, type: .length, mother: .meters),
        UnitDefinition(.inches, "in", "0.0254", base: .meters, type: .length, mother: .feet, longFormName: "inches"),
        UnitDefinition(.feet, "ft", "0.3048", base: .meters, type: .length, longFormName: "foot"),
        UnitDefinition(.yards, "yd", "0.9144", base: .meters, type: .length, mother: .feet, longFormName: "yards"),
        UnitDefinition(.miles, "mi", "1609.344", base: .meters, type: .length, mother: .feet, longFormName: "miles"),
        UnitDefinition(.scandinavianMiles, "smi", "10000", base: .meters, type: .length),
        UnitDefinition(.lightyears, "ly", "9460730472580800", base: .meters, type: .length, longFormName: "light years"),
        UnitDefinition(.astronomicalUnits, "ua", "149597870700", base: .meters, type: .other, unitType: .length),
        UnitDefinition(.nauticalMiles, "NM", "1852", base: .meters, type: .length, longFormName: "nautical miles"),
        UnitDefinition(.fathoms, "ftm", "1.8288", base: .meters, type: .length, longFormName: "fathoms"),
        UnitDefinition(.furlongs, "fur", "201.168", base: .meters, type: .length, longFormName: "furlongs"),
        UnitDefinition(.parsecs, "pc", "30856775814913673", base: .meters, type: .length, longFormName: "parsecs"),
        UnitDefinition(.cycles, "cycle", "1", base: .cycles, type: .other, unitType: .period),
        UnitDefinition(.lux, "lx", "1", base: .undefined, type: .illuminance),
        UnitDefinition(.kilograms, "kg", "1", base: .kilograms, type: .mass, mother: .grams, longFormName: "kilograms"),
        UnitDefinition(.grams, "g", "0.001", base: .kilograms, type: .mass, longFormName: "grams"),
        UnitDefinition(.decigrams, "dg", "0.0001", base: .kilograms, type: .mass, mother: .grams),
        UnitDefinition(.centigrams, "cg", "0.00001", base: .kilograms, type: .mass, mother: .grams),
        UnitDefinition(.milligrams, "mg", "0.000001", base: .kilograms, type: .mass, mother: .grams, longFormName: "milligrams"),
        UnitDefinition(.micrograms, "µg", "0.000000001", base: .kilograms, type: .mass, mother: .grams, longFormName: "micrograms"),
        UnitDefinition(.nanograms, "ng", "0.000000000001", base: .kilograms, type: .mass, mother: .grams, longFormName: "nanograms"),
        UnitDefinition(.picograms, "pg", "0.000000000000001", base: .kilograms, type: .mass, mother: .grams),
        UnitDefinition(.ounces, "oz", "0.028349523125", base: .kilograms, type: .mass, longFormName: "ounces"),
        UnitDefinition(.pounds, "lb", "0.45359237", base: .kilograms, type: .mass, mother: .ounces, longFormName: "pounds"),
        UnitDefinition(.stones, "st", "6.35029318", base: .kilograms, type: .mass, mother: .ounces, longFormName: "stones"),
        UnitDefinition(.metricTons, "t", "1000", base: .kilograms, type: .mass, longFormName: "metric tonnes"),
        UnitDefinition(.shortTons, "ton", "907.18474", base: .kilograms, type: .mass, longFormName: "short tons"),
        UnitDefinition(.carats, "ct", "0.0002", base: .kilograms, type: .mass, longFormName: "carats"),
        UnitDefinition(.ouncesTroy, "oz t", "0.03110348", base: .kilograms, type: .mass, longFormName: "ounces troy"),
        UnitDefinition(.slugs, "slug", "14.5939", base: .kilograms, type: .mass),
        UnitDefinition(.terawatts, "TW", "1000000000000", base: .watts, type: .power, mother: .watts, longFormName: "terawatts"),
        UnitDefinition(.gigawatts, "GW", "1000000000", base: .watts, type: .power, mother: .watts, longFormName: "gigawatts"),
        UnitDefinition(.megawatts, "MW", "1000000", base: .watts, type: .power, longFormName: "megawatts"),
        UnitDefinition(.kilowatts, "kW", "1000", base: .watts, type: .power, mother: .watts, longFormName: "kilowatts"),
        UnitDefinition(.watts, "W", "1", base: .watts, type: .power, longFormName: "watts"),
        UnitDefinition(.milliwatts, "mW", "0.001", base: .watts, type: .power, mother: .watts, longFormName: "milliwatts"),
        UnitDefinition(.microwatts, "µW", "0.000001", base: .watts, type: .power, mother: .watts),
        UnitDefinition(.nanowatts, "nW", "0.000000001", base: .watts, type: .power, mother: .watts),
        UnitDefinition(.picowatts, "pW", "0.000000000001", base: .watts, type: .power, mother: .watts),
        UnitDefinition(.femtowatts, "fW", "0.000000000000001", base: .watts, type: .power, mother: .watts),
        UnitDefinition(.horsepower, "hp", "745.7", base: .watts, type: .power, longFormName: "horsepower"),
        UnitDefinition(.pascals, "Pa", "1", base: .pascals, type: .pressure, longFormName: "pascals"),
        UnitDefinition(.gigapascals, "GPa", "1000000000", base: .pascals, type: .pressure, mother: .pascals, longFormName: "gigapascals"),
        UnitDefinition(.megapascals, "MPa", "1000000", base: .pascals, type: .pressure, mother: .pascals, longFormName: "megapascals"),
        UnitDefinition(.kilopascals, "kPa", "1000", base: .pascals, type: .pressure, mother: .pascals, longFormName: "kilopascals"),
        UnitDefinition(.hectopascals, "hPa", "100", base: .pascals, type: .pressure, mother: .pascals, longFormName: "hectopascals"),
        UnitDefinition(.inchesOfMercury, "inHg", "3386.39", base: .pascals, type: .pressure),
        UnitDefinition(.atmospheres, "atm", "101325", base: .pascals, type: .pressure, longFormName: "atmospheres"),
        UnitDefinition(.bars, "bar", "100000", base: .pascals, type: .pressure, longFormName: "bars"),
        UnitDefinition(.millibars, "mbar", "100", base: .pascals, type: .pressure, mother: .bars, longFormName: "millibars"),
        UnitDefinition(.millimetersOfMercury, "mmHg", "133.322", base: .pascals, type: .pressure),
        UnitDefinition(.poundsForcePerSquareInch, "psi", "6894.76", base: .pascals, type: .pressure, longFormName: "pounds of force per square inch"),
        UnitDefinition(.kilopoundsForcePerSquareInch, "ksi", "6894760", base: .pascals, type: .pressure, longFormName: "kilopounds of force per square inch"),
        UnitDefinition(.megapoundsForcePerSquareInch, "Mpsi", "6894760000", base: .pascals, type: .pressure, longFormName: "megapound of force per square inch"),
        UnitDefinition(.metersPerSecond, "m/s", "1", base: .metersPerSecond, type: .speed, longFormName: "meters per second"),
        UnitDefinition(.feetPerSecond, "ft/s", "0.3048", base: .metersPerSecond, type: .speed, longFormName: "foot per second"),
        UnitDefinition(.kilometersPerHour, "km/h", "0.277777777777777777777777777777777777777", base: .metersPerSecond, type: .speed, mother: .metersPerSecond, longFormName: "kilometers per hour"),
        UnitDefinition(.milesPerHour, "mph", "0.44704", base: .metersPerSecond, type: .speed, longFormName: "miles per hour"),
        UnitDefinition(.knots, "kn", "0.514444444444444444", base: .metersPerSecond, type: .speed, longFormName: "knots"),
        UnitDefinition(.kelvin, "K", "1", base: .kelvin, type: .temperature, longFormName: "kelvin"),
        UnitDefinition(.celsius, "°C", "1", constant: "273.15", base: .kelvin, type: .temperature, longFormName: "degrees celsius"),
        UnitDefinition(.fahrenheit, "°F", "0.55555555555555555555555555555555555555", constant: "255.37222222222222222222222222222222222", base: .kelvin, type: .temperature, longFormName: "degrees fahrenheit"),
        UnitDefinition(.liters, "L", "0.001", base: .cubicMeters, type: .volume, longFormName: "liters"),
        UnitDefinition(.kiloliters, "kL", "1", base: .cubicMeters, type: .volume, mother: .liters, longFormName: "kiloliters"),
        UnitDefinition(.megaliters, "ML", "1000", base: .cubicMeters, type: .volume, mother: .liters, longFormName: "megaliters"),
        UnitDefinition(.milliliters, "mL", "0.000001", base: .cubicMeters, type: .volume, mother: .liters, longFormName: "milliliters"),
        UnitDefinition(.microliters, "µL", "0.000000001", base: .cubicMeters, type: .volume, mother: .liters, longFormName: "microliters"),
        UnitDefinition(.nanoliters, "nL", "0.000000000001", base: .cubicMeters, type: .volume, mother: .liters, longFormName: "nanoliters"),
        UnitDefinition(.centiliters, "cL", "0.00001", base: .cubicMeters, type: .volume, mother: .liters, longFormName: "centiliters"),
        UnitDefinition(.deciliters, "dL", "0.0001", base: .cubicMeters, type: .volume, mother: .liters, longFormName: "deciliters"),
        UnitDefinition(.cubicKilometers, "km³", "1000000000", base: .cubicMeters, type: .volume, mother: .cubicMeters, longFormName: "cubic kilometers"),
        UnitDefinition(.cubicMeters, "m³", "1", base: .cubicMeters, type: .volume, longFormName: "cubic meters"),
        UnitDefinition(.cubicDecimeters, "dm³", "0.001", base: .cubicMeters, type: .volume, longFormName: "cubic decimeters"),
        UnitDefinition(.cubicCentimeters, "cm³", "0.000001", base: .cubicMeters, type: .volume, mother: .cubicMeters, longFormName: "cubic centimeters"),
        UnitDefinition(.cubicMillimeters, "mm³", "0.000000001", base: .cubicMeters, type: .volume, mother: .cubicMeters, longFormName: "cubic millimeters"),
        UnitDefinition(.cubicNanometers, "nm³", "0.000000000000000000000000001", base: .cubicMeters, type: .volume, mother: .cubicMeters, longFormName: "cubic nanometers"),
        UnitDefinition(.cubicMicrometers, "µm³", "0.000000000000000001", base: .cubicMeters, type: .volume, mother: .cubicMeters, longFormName: "cubic micrometers"),
        UnitDefinition(.cubicInches, "in³", "0.000016387064", base: .cubicMeters, type: .volume, mother: .cubicFeet, longFormName: "cubic inches"),
        UnitDefinition(.cubicFeet, "ft³", "0.028316846592", base: .cubicMeters, type: .volume, longFormName: "cubic foot"),
        UnitDefinition(.cubicYards, "yd³", "0.764554857984", base: .cubicMeters, type: .volume, mother: .cubicFeet, longFormName: "cubic yards"),
        UnitDefinition(.cubicMiles, "mi³", "4168181825.440579584", base: .cubicMeters, type: .volume, mother: .cubicFeet, longFormName: "cubic miles"),
        UnitDefinition(.acreFeet, "af", "1233.48183", base: .cubicMeters, type: .volume, longFormName: "acre feet"),
        UnitDefinition(.bushels, "bsh", "0.0352391", base: .cubicMeters, type: .volume, longFormName: "bushels"),
        UnitDefinition(.barrels, "bbl", "0.158987", base: .cubicMeters, type: .volume, longFormName: "barrels"),
        UnitDefinition(.teaspoons, "tsp", "0.00000492892159375", base: .cubicMeters, type: .volume, longFormName: "teaspoons"),
        UnitDefinition(.tablespoons, "tbsp", "0.00001478676478125", base: .cubicMeters, type: .volume, longFormName: "tablespoons"),
        UnitDefinition(.fluidOunces, "fl oz", "0.0000295735295625", base: .cubicMeters, type: .volume, longFormName: "fluid ounces"),
        UnitDefinition(.cups, "cup", "0.0002365882365", base: .cubicMeters, type: .volume, longFormName: "cups"),
        UnitDefinition(.pints, "pt", "0.000473176473", base: .cubicMeters, type: .volume, longFormName: "pints"),
        UnitDefinition(.quarts, "qt", "0.000946352946", base: .cubicMeters, type: .volume, longFormName: "quarts"),
        UnitDefinition(.gallons, "gal", "0.003785411784", base: .cubicMeters, type: .volume, longFormName: "gallons"),
        UnitDefinition(.imperialTeaspoons, "tsp", "0.00000591938802083333", base: .cubicMeters, type: .volume, longFormName: "imperial teaspoons"),
        UnitDefinition(.imperialTablespoons, "tbsp", "0.0000177581640625", base: .cubicMeters, type: .volume, longFormName: "imperial tablespoons"),
        UnitDefinition(.imperialFluidOunces, "fl oz", "0.0000284130625", base: .cubicMeters, type: .volume, longFormName: "imperial fluid ounces"),
        UnitDefinition(.imperialPints, "pt", "0.000568261", base: .cubicMeters, type: .volume, longFormName: "imperial pints"),
        UnitDefinition(.imperialQuarts, "qt", "0.00113652", base: .cubicMeters, type: .volume, longFormName: "imperial quarts"),
        UnitDefinition(.imperialGallons, "gal", "0.00454609", base: .cubicMeters, type: .volume, longFormName: "imperial gallons"),
        UnitDefinition(.metricCups, "metric cup", "0.00025", base: .cubicMeters, type: .volume, longFormName: "metric cups"),
        UnitDefinition(.metricTeaspoons, "tsp", "0.000005", base: .cubicMeters, type: .other, unitType: .volume),
        UnitDefinition(.metricTablespoons, "tbsp", "0.000015", base: .cubicMeters, type: .other, unitType: .volume),
        UnitDefinition(.metricAUTablespoons, "tbsp", "0.00002", base: .cubicMeters, type: .other, unitType: .volume),
        UnitDefinition(.ppi, "PPI", "1", base: .ppi, type: .screenDensity, longFormName: "pixels per inch"),
        UnitDefinition(.pixel, "px", "0.000264583333333333333333333333333335", base: .meters, type: .length, longFormName: "pixels"),
        UnitDefinition(.em, "em", "0.00423333333333333333333333333333336", base: .meters, type: .length, longFormName: "em"),
        UnitDefinition(.rem, "rem", "0.00423333333333333333333333333333336", base: .meters, type: .length, longFormName: "rem"),
        UnitDefinition(.point, "pt", "0.00035277777777777777777777777777778", base: .meters, type: .length, longFormName: "PostScript points"),
        UnitDefinition(.frames, "frames", "1", base: .frames, type: .frames, longFormName: "frame"),
        UnitDefinition(.milligramsPerDeciliter, "mg/dL", "0.01", base: .gramsPerLiter, type: .concentrationMass),
        UnitDefinition(.partsPerMillion, "ppm", "1", base: .partsPerMillion, type: .dispersion),
        UnitDefinition(.moles, "mol", "1", base: .moles, type: .amountOfSubstance, longFormName: "moles"),
        UnitDefinition(.millimoles, "mmol", "0.001", base: .moles, type: .amountOfSubstance, longFormName: "millimole"),
        UnitDefinition(.micromoles, "µmol", "0.000001", base: .moles, type: .amountOfSubstance, longFormName: "micromole"),
        UnitDefinition(.nanomoles, "nmol", "0.000000001", base: .moles, type: .amountOfSubstance, longFormName: "nanomole"),
        UnitDefinition(.molar, "ᴍ", "1", base: .molar, type: .amountOfSubstance, unitType: .substanceConcentraion, longFormName: "molars"),
        UnitDefinition(.newtons, "N", "1", base: .newtons, type: .force, longFormName: "newtons"),
        UnitDefinition(.kilonewtons, "kN", "1000", base: .newtons, type: .force, mother: .newtons, longFormName: "kilonewtons"),
        UnitDefinition(.meganewtons, "MN", "1000000", base: .newtons, type: .force, mother: .newtons, longFormName: "meganewtons"),
        UnitDefinition(.giganewtons, "GN", "1000000000", base: .newtons, type: .force, mother: .newtons, longFormName: "giganewtons"),
        UnitDefinition(.millinewtons, "mN", "0.001", base: .newtons, type: .force, mother: .newtons, longFormName: "millinewtons"),
        UnitDefinition(.micronewtons, "μN", "0.000001", base: .newtons, type: .force, mother: .newtons, longFormName: "micronewtons"),
        UnitDefinition(.nanonewtons, "nN", "0.000000001", base: .newtons, type: .force, mother: .newtons, longFormName: "nanonewtons"),
        UnitDefinition(.poundals, "pdl", "0.138254954376", base: .newtons, type: .force, longFormName: "poundals"),
        UnitDefinition(.poundsOfForce, "lbf", "4.4482216152605", base: .newtons, type: .force, longFormName: "pounds of force"),
        UnitDefinition(.ouncesOfForce, "ozf", "0.27801385", base: .newtons, type: .force),
        UnitDefinition(.newtonMeters, "N⋅m", "1", base: .newtonMeters, type: .torque, longFormName: "newton meters"),
        UnitDefinition(.poundFeet, "lbf⋅ft", "1.35582", base: .newtonMeters, type: .torque, longFormName: "foot pounds"),
        UnitDefinition(.poundInches, "lbf⋅in", "0.1129848", base: .newtonMeters, type: .torque, longFormName: "pound inches"),
        UnitDefinition(.ounceInches, "ozf⋅in", "0.00706155", base: .newtonMeters, type: .torque, longFormName: "ounch inches"),
        UnitDefinition(.metersPerSecondSquared, "m/s²", "1", base: .metersPerSecondSquared, type: .acceleration, longFormName: "meters per second squared"),
        UnitDefinition(.feetPerSecondSquared, "ft/s²", "0.3048", base: .metersPerSecondSquared, type: .acceleration, longFormName: "foot per second squared"),
        UnitDefinition(.gravity, "g", "9.80665", base: .metersPerSecondSquared, type: .acceleration),
        UnitDefinition(.coulombs, "coulombs", "1", base: .coulombs, type: .electricCharge, longFormName: "coulombs"),
        UnitDefinition(.megaampereHours, "MAh", "3600000000", base: .coulombs, type: .electricCharge, mother: .ampereHours, longFormName: "megaampere hours"),
        UnitDefinition(.kiloampereHours, "kAh", "3600000", base: .coulombs, type: .electricCharge, mother: .ampereHours, longFormName: "kiloampere hours"),
        UnitDefinition(.ampereHours, "Ah", "3600", base: .coulombs, type: .electricCharge, longFormName: "ampere hours"),
        UnitDefinition(.milliampereHours, "mAh", "3.6", base: .coulombs, type: .electricCharge, mother: .ampereHours, longFormName: "milliampere hours"),
        UnitDefinition(.microampereHours, "µAh", "0.0036", base: .coulombs, type: .electricCharge, mother: .ampereHours, longFormName: "microampere hours"),
        UnitDefinition(.megaamperes, "megaamps", "1000000", base: .amperes, type: .electricCurrent, mother: .amperes, longFormName: "megaamperes"),
        UnitDefinition(.kiloamperes, "kiloamps", "1000", base: .amperes, type: .electricCurrent, mother: .amperes, longFormName: "kiloamperes"),
        UnitDefinition(.amperes, "amps", "1", base: .amperes, type: .electricCurrent, longFormName: "amperes"),
        UnitDefinition(.milliamperes, "milliamps", "0.001", base: .amperes, type: .electricCurrent, mother: .amperes, longFormName: "milliamperes"),
        UnitDefinition(.microamperes, "microamps", "0.000001", base: .amperes, type: .electricCurrent, mother: .amperes, longFormName: "microamperes"),
        UnitDefinition(.megavolts, "MV", "1000000", base: .volts, type: .electricPotential, mother: .volts, longFormName: "megavolts"),
        UnitDefinition(.kilovolts, "kV", "1000", base: .volts, type: .electricPotential, mother: .volts, longFormName: "kilovolts"),
        UnitDefinition(.volts, "V", "1", base: .volts, type: .electricPotential, longFormName: "volts"),
        UnitDefinition(.millivolts, "mV", "0.001", base: .volts, type: .electricPotential, mother: .volts, longFormName: "millivolts"),
        UnitDefinition(.microvolts, "µV", "0.000001", base: .volts, type: .electricPotential, mother: .volts, longFormName: "microvolts"),
        UnitDefinition(.megaohms, "MΩ", "1000000", base: .ohms, type: .electricResistance, mother: .ohms, longFormName: "megaohms"),
        UnitDefinition(.kiloohms, "kΩ", "1000", base: .ohms, type: .electricResistance, mother: .ohms, longFormName: "kiloohms"),
        UnitDefinition(.ohms, "Ω", "1", base: .ohms, type: .electricResistance, longFormName: "ohms"),
        UnitDefinition(.milliohms, "mΩ", "0.001", base: .ohms, type: .electricResistance, mother: .ohms, longFormName: "milliohms"),
        UnitDefinition(.microohms, "µΩ", "0.000001", base: .ohms, type: .electricResistance, mother: .ohms, longFormName: "microohms"),
        UnitDefinition(.siemens, "siemens", "1", base: .siemens, type: .electricConductance, longFormName: "siemens"),
        UnitDefinition(.kilosiemens, "kilosiemens", "1000", base: .siemens, type: .electricConductance, mother: .siemens, longFormName: "kilosiemens"),
        UnitDefinition(.megasiemens, "megasiemens", "1000000", base: .siemens, type: .electricConductance, mother: .siemens, longFormName: "megasiemens"),
        UnitDefinition(.millisiemens, "millisiemens", "0.001", base: .siemens, type: .electricConductance, mother: .siemens, longFormName: "millisiemens"),
        UnitDefinition(.microsiemens, "microsiemens", "0.000001", base: .siemens, type: .electricConductance, mother: .siemens, longFormName: "microsiemens"),
        UnitDefinition(.henrys, "henrys", "1", base: .henrys, type: .electricalInductance, longFormName: "henrys"),
        UnitDefinition(.kilohenrys, "kilohenrys", "1000", base: .henrys, type: .electricalInductance, mother: .henrys, longFormName: "kilohenrys"),
        UnitDefinition(.megahenrys, "megahenrys", "1000000", base: .henrys, type: .electricalInductance, mother: .henrys, longFormName: "megahenrys"),
        UnitDefinition(.millihenrys, "millihenrys", "0.001", base: .henrys, type: .electricalInductance, mother: .henrys, longFormName: "millihenrys"),
        UnitDefinition(.microhenrys, "microhenrys", "0.000001", base: .henrys, type: .electricalInductance, mother: .henrys, longFormName: "microhenrys"),
        UnitDefinition(.farads, "farads", "1", base: .farads, type: .electricalCapacitance, longFormName: "farads"),
        UnitDefinition(.kilofarads, "kilofarads", "1000", base: .farads, type: .electricalCapacitance, mother: .farads, longFormName: "kilofarads"),
        UnitDefinition(.megafarads, "megafarads", "1000000", base: .farads, type: .electricalCapacitance, mother: .farads, longFormName: "megafarads"),
        UnitDefinition(.millifarads, "millifarads", "0.001", base: .farads, type: .electricalCapacitance, mother: .farads, longFormName: "millifarads"),
        UnitDefinition(.microfarads, "microfarads", "0.000001", base: .farads, type: .electricalCapacitance, mother: .farads, longFormName: "microfarads"),
        UnitDefinition(.webers, "Wb", "1", base: .webers, type: .magneticFlux, longFormName: "webers"),
        UnitDefinition(.kilowebers, "kWb", "1000", base: .webers, type: .magneticFlux, mother: .webers, longFormName: "kilowebers"),
        UnitDefinition(.megawebers, "MWb", "1000000", base: .webers, type: .magneticFlux, mother: .webers, longFormName: "megawebers"),
        UnitDefinition(.milliwebers, "mWb", "0.001", base: .webers, type: .magneticFlux, mother: .webers, longFormName: "milliwebers"),
        UnitDefinition(.microwebers, "µWb", "0.000001", base: .webers, type: .magneticFlux, mother: .webers, longFormName: "microwebers"),
        UnitDefinition(.teslas, "teslas", "1", base: .teslas, type: .magneticFluxDensity, longFormName: "teslas"),
        UnitDefinition(.kiloteslas, "kiloteslas", "1000", base: .teslas, type: .magneticFluxDensity, mother: .teslas, longFormName: "kiloteslas"),
        UnitDefinition(.megateslas, "megateslas", "1000000", base: .teslas, type: .magneticFluxDensity, mother: .teslas, longFormName: "megateslas"),
        UnitDefinition(.milliteslas, "milliteslas", "0.001", base: .teslas, type: .magneticFluxDensity, mother: .teslas, longFormName: "milliteslas"),
        UnitDefinition(.microteslas, "microteslas", "0.000001", base: .teslas, type: .magneticFluxDensity, mother: .teslas, longFormName: "microteslas"),
        UnitDefinition(.bytes, "B", "1", base: .bytes, type: .dataStorage, longFormName: "bytes"),
        UnitDefinition(.bits, "bit", "0.125", base: .bytes, type: .dataStorage, longFormName: "bits"),
        UnitDefinition(.nibbles, "nibble", "0.5", base: .bytes, type: .other, unitType: .dataStorage),
        UnitDefinition(.yottabytes, "YB", "1000000000000000000000000", base: .bytes, type: .dataStorage, mother: .bytes, longFormName: "yottabytes"),
        UnitDefinition(.zettabytes, "ZB", "1000000000000000000000", base: .bytes, type: .dataStorage, mother: .bytes, longFormName: "zettabytes"),
        UnitDefinition(.exabytes, "EB", "1000000000000000000", base: .bytes, type: .dataStorage, mother: .bytes, longFormName: "exabytes"),
        UnitDefinition(.petabytes, "PB", "1000000000000000", base: .bytes, type: .dataStorage, mother: .bytes, longFormName: "petabytes"),
        UnitDefinition(.terabytes, "TB", "1000000000000", base: .bytes, type: .dataStorage, mother: .bytes, longFormName: "terabytes"),
        UnitDefinition(.gigabytes, "GB", "1000000000", base: .bytes, type: .dataStorage, mother: .bytes, longFormName: "gigabytes"),
        UnitDefinition(.megabytes, "MB", "1000000", base: .bytes, type: .dataStorage, mother: .bytes, longFormName: "megabytes"),
        UnitDefinition(.kilobytes, "kB", "1000", base: .bytes, type: .dataStorage, mother: .bytes, longFormName: "kilobytes"),
        UnitDefinition(.yottabits, "Ybit", "125000000000000000000000", base: .bytes, type: .dataStorage, mother: .bits, longFormName: "yottabits"),
        UnitDefinition(.zettabits, "Zbit", "125000000000000000000", base: .bytes, type: .dataStorage, mother: .bits, longFormName: "zettabits"),
        UnitDefinition(.exabits, "Ebit", "125000000000000000", base: .bytes, type: .dataStorage, mother: .bits, longFormName: "exabits"),
        UnitDefinition(.petabits, "Pbit", "125000000000000", base: .bytes, type: .dataStorage, mother: .bits, longFormName: "petabits"),
        UnitDefinition(.terabits, "Tbit", "125000000000", base: .bytes, type: .dataStorage, mother: .bits, longFormName: "terabits"),
        UnitDefinition(.gigabits, "Gbit", "125000000", base: .bytes, type: .dataStorage, mother: .bits, longFormName: "gigabits"),
        UnitDefinition(.megabits, "Mbit", "125000", base: .bytes, type: .dataStorage, mother: .bits, longFormName: "megabits"),
        UnitDefinition(.kilobits, "kbit", "125", base: .bytes, type: .dataStorage, mother: .bits, longFormName: "kilobits"),
        UnitDefinition(.yobibytes, "YiB", "1208925819614629174706176", base: .bytes, type: .dataStorage, mother: .bytes, longFormName: "yobibytes"),
        UnitDefinition(.zebibytes, "ZiB", "1180591620717411303424", base: .bytes, type: .dataStorage, mother: .bytes, longFormName: "zebibytes"),
        UnitDefinition(.exbibytes, "EiB", "1152921504606846976", base: .bytes, type: .dataStorage, mother: .bytes, longFormName: "exbibytes"),
        UnitDefinition(.pebibytes, "PiB", "1125899906842624", base: .bytes, type: .dataStorage, mother: .bytes, longFormName: "pebibytes"),
        UnitDefinition(.tebibytes, "TiB", "1099511627776", base: .bytes, type: .dataStorage, mother: .bytes, longFormName: "tebibytes"),
        UnitDefinition(.gibibytes, "GiB", "1073741824", base: .bytes, type: .dataStorage, mother: .bytes, longFormName: "gibibytes"),
        UnitDefinition(.mebibytes, "MiB", "1048576", base: .bytes, type: .dataStorage, mother: .bytes, longFormName: "mebibytes"),
        UnitDefinition(.kibibytes, "KiB", "1024", base: .bytes, type: .dataStorage, mother: .bytes, longFormName: "kibibytes"),
        UnitDefinition(.yobibits, "Yib", "151115727451828646838272", base: .bytes, type: .dataStorage, mother: .bits, longFormName: "yobibits"),
        UnitDefinition(.zebibits, "Zib", "147573952589676412928", base: .bytes, type: .dataStorage, mother: .bits, longFormName: "zebibits"),
        UnitDefinition(.exbibits, "Eib", "144115188075855872", base: .bytes, type: .dataStorage, mother: .bits, longFormName: "exbibits"),
        UnitDefinition(.pebibits, "Pib", "140737488355328", base: .bytes, type: .dataStorage, mother: .bits, longFormName: "pebibits"),
        UnitDefinition(.tebibits, "Tib", "137438953472", base: .bytes, type: .dataStorage, mother: .bits, longFormName: "tebibits"),
        UnitDefinition(.gibibits, "Gib", "134217728", base: .bytes, type: .dataStorage, mother: .bits, longFormName: "gibibits"),
        UnitDefinition(.mebibits, "Mib", "131072", base: .bytes, type: .dataStorage, mother: .bits, longFormName: "mebibits"),
        UnitDefinition(.kibibits, "Kib", "128", base: .bytes, type: .dataStorage, mother: .bits, longFormName: "kibibits"),
        UnitDefinition(.bytesPerSecond, "Bps", "1", base: .bytesPerSecond, type: .dataTransfer, longFormName: "bytes per second"),
        UnitDefinition(.bitsPerSecond, "bps", "0.125", base: .bytesPerSecond, type: .dataTransfer, longFormName: "bits per second"),
        UnitDefinition(.yottabytesPerSecond, "YBps", "1000000000000000000000000", base: .bytesPerSecond, type: .dataTransfer, mother: .bytesPerSecond, longFormName: "yottabytes per second"),
        UnitDefinition(.zettabytesPerSecond, "ZBps", "1000000000000000000000", base: .bytesPerSecond, type: .dataTransfer, mother: .bytesPerSecond, longFormName: "zettabytes per second"),
        UnitDefinition(.exabytesPerSecond, "EBps", "1000000000000000000", base: .bytesPerSecond, type: .dataTransfer, mother: .bytesPerSecond, longFormName: "exabytes per second"),
        UnitDefinition(.petabytesPerSecond, "PBps", "1000000000000000", base: .bytesPerSecond, type: .dataTransfer, mother: .bytesPerSecond, longFormName: "petabytes per second"),
        UnitDefinition(.terabytesPerSecond, "TBps", "1000000000000", base: .bytesPerSecond, type: .dataTransfer, mother: .bytesPerSecond, longFormName: "terabytes per second"),
        UnitDefinition(.gigabytesPerSecond, "GBps", "1000000000", base: .bytesPerSecond, type: .dataTransfer, mother: .bytesPerSecond, longFormName: "gigabytes per second"),
        UnitDefinition(.megabytesPerSecond, "MBps", "1000000", base: .bytesPerSecond, type: .dataTransfer, mother: .bytesPerSecond, longFormName: "megabytes per second"),
        UnitDefinition(.kilobytesPerSecond, "KBps", "1000", base: .bytesPerSecond, type: .dataTransfer, mother: .bytesPerSecond, longFormName: "kilobytes per second"),
        UnitDefinition(.yottabitsPerSecond, "Ybps", "125000000000000000000000", base: .bytesPerSecond, type: .dataTransfer, mother: .bitsPerSecond, longFormName: "yottabits per second"),
        UnitDefinition(.zettabitsPerSecond, "Zbps", "125000000000000000000", base: .bytesPerSecond, type: .dataTransfer, mother: .bitsPerSecond, longFormName: "zettabits per second"),
        UnitDefinition(.exabitsPerSecond, "Ebps", "125000000000000000", base: .bytesPerSecond, type: .dataTransfer, mother: .bitsPerSecond, longFormName: "exabits per second"),
        UnitDefinition(.petabitsPerSecond, "Pbps", "125000000000000", base: .bytesPerSecond, type: .dataTransfer, mother: .bitsPerSecond, longFormName: "petabits per second"),
        UnitDefinition(.terabitsPerSecond, "Tbps", "125000000000", base: .bytesPerSecond, type: .dataTransfer, mother: .bitsPerSecond, longFormName: "terabits per second"),
        UnitDefinition(.gigabitsPerSecond, "Gbps", "125000000", base: .bytesPerSecond, type: .dataTransfer, mother: .bitsPerSecond, longFormName: "gigabits per second"),
        UnitDefinition(.megabitsPerSecond, "Mbps", "125000", base: .bytesPerSecond, type: .dataTransfer, mother: .bitsPerSecond, longFormName: "megabits per second"),
        UnitDefinition(.kilobitsPerSecond, "Kbps", "125", base: .bytesPerSecond, type: .dataTransfer, mother: .bitsPerSecond, longFormName: "kilobits per second"),
        UnitDefinition(.yobibytesPerSecond, "YiBps", "1208925819614629174706176", base: .bytesPerSecond, type: .dataTransfer, mother: .bytesPerSecond, longFormName: "yobibytes per second"),
        UnitDefinition(.zebibytesPerSecond, "ZiBps", "1180591620717411303424", base: .bytesPerSecond, type: .dataTransfer, mother: .bytesPerSecond, longFormName: "zebibytes per second"),
        UnitDefinition(.exbibytesPerSecond, "EiBps", "1152921504606846976", base: .bytesPerSecond, type: .dataTransfer, mother: .bytesPerSecond, longFormName: "exbibytes per second"),
        UnitDefinition(.pebibytesPerSecond, "PiBps", "1125899906842624", base: .bytesPerSecond, type: .dataTransfer, mother: .bytesPerSecond, longFormName: "pebibytes per second"),
        UnitDefinition(.tebibytesPerSecond, "TiBps", "1099511627776", base: .bytesPerSecond, type: .dataTransfer, mother: .bytesPerSecond, longFormName: "tebibytes per second"),
        UnitDefinition(.gibibytesPerSecond, "GiBps", "1073741824", base: .bytesPerSecond, type: .dataTransfer, mother: .bytesPerSecond, longFormName: "gibibytes per second"),
        UnitDefinition(.mebibytesPerSecond, "MiBps", "1048576", base: .bytesPerSecond, type: .dataTransfer, mother: .bytesPerSecond, longFormName: "mebibytes per second"),
        UnitDefinition(.kibibytesPerSecond, "KiBps", "1024", base: .bytesPerSecond, type: .dataTransfer, mother: .bytesPerSecond, longFormName: "kibibytes per second"),
        UnitDefinition(.yobibitsPerSecond, "Yibps", "151115727451828646838272", base: .bytesPerSecond, type: .dataTransfer, mother: .bitsPerSecond, longFormName: "yobibits per second"),
        UnitDefinition(.zebibitsPerSecond, "Zibps", "147573952589676412928", base: .bytesPerSecond, type: .dataTransfer, mother: .bitsPerSecond, longFormName: "zebibits per second"),
        UnitDefinition(.exbibitsPerSecond, "Eibps", "144115188075855872", base: .bytesPerSecond, type: .dataTransfer, mother: .bitsPerSecond, longFormName: "exbibits per second"),
        UnitDefinition(.pebibitsPerSecond, "Pibps", "140737488355328", base: .bytesPerSecond, type: .dataTransfer, mother: .bitsPerSecond, longFormName: "pebibits per second"),
        UnitDefinition(.tebibitsPerSecond, "Tibps", "137438953472", base: .bytesPerSecond, type: .dataTransfer, mother: .bitsPerSecond, longFormName: "tebibits per second"),
        UnitDefinition(.gibibitsPerSecond, "Gibps", "134217728", base: .bytesPerSecond, type: .dataTransfer, mother: .bitsPerSecond, longFormName: "gibibits per second"),
        UnitDefinition(.mebibitsPerSecond, "Mibps", "131072", base: .bytesPerSecond, type: .dataTransfer, mother: .bitsPerSecond, longFormName: "mebibits per second"),
        UnitDefinition(.kibibitsPerSecond, "Kibps", "128", base: .bytesPerSecond, type: .dataTransfer, mother: .bitsPerSecond, longFormName: "kibibits per second"),
    ]
}

extension UnitType {
    public var label: String {
        switch self {
        case .acceleration: "Acceleration"
        case .amountOfSubstance: "Amount of Substance"
        case .angle: "Angle"
        case .angularVelocity: "Angular Velocity"
        case .area: "Area"
        case .concentrationMass: "Undefined"
        case .currency: "Currency"
        case .dataStorage: "Data Storage"
        case .dataTransfer: "Data Transfer"
        case .dispersion: "Undefined"
        case .duration: "Time"
        case .electricCharge: "Electric Charge"
        case .electricCurrent: "Electric Current"
        case .electricPotential: "Electrical Potential"
        case .electricResistance: "Electrical Resistance"
        case .electricConductance: "Electric Conductance"
        case .electricalInductance: "Electric Inductance"
        case .electricalCapacitance: "Electric Capacitance"
        case .magneticFlux: "Magnetic Flux"
        case .magneticFluxDensity: "Magnetic Flux Density"
        case .energy: "Energy"
        case .force: "Force"
        case .frameRate: "Frame Rate"
        case .frames: "Undefined"
        case .frequency: "Frequency"
        case .fuelConsumption: "Fuel Consumption"
        case .fuelEconomy: "Fuel Economy"
        case .illuminance: "Undefined"
        case .length: "Length"
        case .mass: "Mass"
        case .other: "Other Unit Kind"
        case .period: "Period"
        case .power: "Power"
        case .pressure: "Pressure"
        case .screenDensity: "Undefined"
        case .speed: "Speed"
        case .substanceConcentraion: "Undefined"
        case .temperature: "Temperature"
        case .torque: "Torque"
        case .volume: "Volume"
        }
    }

    public var baseUnitIdentifier: UnitIdentifier {
        switch self {
        case .acceleration: .metersPerSecondSquared
        case .amountOfSubstance: .moles
        case .angle: .degrees
        case .angularVelocity: .radiansPerSecond
        case .area: .squareMeters
        case .concentrationMass: .gramsPerLiter
        case .currency: .currencyUSD
        case .dataStorage: .bytes
        case .dataTransfer: .bytesPerSecond
        case .dispersion: .partsPerMillion
        case .duration: .seconds
        case .electricCharge: .coulombs
        case .electricCurrent: .amperes
        case .electricPotential: .volts
        case .electricResistance: .ohms
        case .electricConductance: .seconds
        case .electricalInductance: .seconds
        case .electricalCapacitance: .seconds
        case .magneticFlux: .seconds
        case .magneticFluxDensity: .seconds
        case .energy: .joules
        case .force: .newtons
        case .frameRate: .framesPerSecond
        case .frames: .frames
        case .frequency: .hertz
        case .fuelConsumption: .litersPerKilometer
        case .fuelEconomy: .kilometersPerLiter
        case .illuminance: .lux
        case .length: .meters
        case .mass: .kilograms
        case .other: .seconds
        case .period: .cycles
        case .power: .watts
        case .pressure: .pascals
        case .screenDensity: .seconds
        case .speed: .metersPerSecond
        case .substanceConcentraion: .seconds
        case .temperature: .kelvin
        case .torque: .newtonMeters
        case .volume: .liters
        }
    }

    public var associatedOtherUnits: [UnitIdentifier] {
        switch self {
        case .acceleration: [.metersPerSecondSquared, .feetPerSecondSquared]
        case .amountOfSubstance: [.moles, .millimoles, .micromoles, .nanomoles]
        case .angle: [.degrees, .radians]
        case .angularVelocity: [.revolutionsPerMinute, .radiansPerSecond, .revolutionsPerSecond]
        case .area: [.squareMeters, .squareMegameters, .squareKilometers, .squareCentimeters, .squareDecimeters, .squareMillimeters, .squareMicrometers, .squareNanometers, .squareInches, .squareFeet, .squareYards, .squareMiles, .acres, .ares, .hectares]
        case .concentrationMass: [.gramsPerLiter]
        case .currency: [.currencyADA, .currencyAED, .currencyAFN, .currencyALL, .currencyAMD, .currencyANG, .currencyAOA, .currencyARS, .currencyAUD, .currencyAWG, .currencyAZN, .currencyBAM, .currencyBBD, .currencyBCH, .currencyBDT, .currencyBGN, .currencyBHD, .currencyBIF, .currencyBMD, .currencyBNB, .currencyBND, .currencyBOB, .currencyBRL, .currencyBSD, .currencyBSV, .currencyBTC, .currencyBTN, .currencyBWP, .currencyBYN, .currencyBZD, .currencyCAD, .currencyCDF, .currencyCHF, .currencyCLF, .currencyCLP, .currencyCNY, .currencyCOP, .currencyCRC, .currencyCUC, .currencyCVE, .currencyCZK, .currencyDASH, .currencyDJF, .currencyDKK, .currencyDOGE, .currencyDOP, .currencyDZD, .currencyEGP, .currencyEOS, .currencyERN, .currencyETB, .currencyETC, .currencyETH, .currencyEUR, .currencyFJD, .currencyFKP, .currencyGBP, .currencyGEL, .currencyGGP, .currencyGHS, .currencyGIP, .currencyGMD, .currencyGNF, .currencyGTQ, .currencyGYD, .currencyHKD, .currencyHNL, .currencyHRK, .currencyHTG, .currencyHUF, .currencyIDR, .currencyILS, .currencyIMP, .currencyINR, .currencyIQD, .currencyIRR, .currencyISK, .currencyJEP, .currencyJMD, .currencyJOD, .currencyJPY, .currencyKES, .currencyKGS, .currencyKHR, .currencyKMF, .currencyKPW, .currencyKRW, .currencyKWD, .currencyKYD, .currencyKZT, .currencyLAK, .currencyLBP, .currencyLKR, .currencyLRD, .currencyLSL, .currencyLTC, .currencyLTL, .currencyLVL, .currencyLYD, .currencyMAD, .currencyMDL, .currencyMGA, .currencyMKD, .currencyMMK, .currencyMNT, .currencyMOP, .currencyMRU, .currencyMUR, .currencyMVR, .currencyMWK, .currencyMXN, .currencyMYR, .currencyMZN, .currencyNAD, .currencyNEO, .currencyNGN, .currencyNIO, .currencyNOK, .currencyNPR, .currencyNZD, .currencyOMR, .currencyPAB, .currencyPEN, .currencyPGK, .currencyPHP, .currencyPKR, .currencyPLN, .currencyPYG, .currencyQAR, .currencyRON, .currencyRSD, .currencyRUB, .currencyRWF, .currencySAR, .currencySBD, .currencySCR, .currencySDG, .currencySEK, .currencySGD, .currencySHP, .currencySLL, .currencySOS, .currencySOL, .currencyAVAX, .currencyLUNA, .currencyDOT, .currencyPOL, .currencySHIB, .currencySRD, .currencySTD, .currencySVC, .currencySYP, .currencySZL, .currencyTHB, .currencyTJS, .currencyTMT, .currencyTND, .currencyTOP, .currencyTRX, .currencyTRY, .currencyTTD, .currencyTWD, .currencyTZS, .currencyUAH, .currencyUGX, .currencyUSD, .currencyUSDT, .currencyUYU, .currencyUZS, .currencyVES, .currencyVND, .currencyVUV, .currencyWST, .currencyXAF, .currencyXAG, .currencyXAU, .currencyXCD, .currencyXDR, .currencyXLM, .currencyXMR, .currencyXOF, .currencyXPF, .currencyXRP, .currencyYER, .currencyZAR, .currencyZMK, .currencyZMW, .currencyZWL, .currencySatoshi, .currencyWei, .currencyGwei, .currencyDollarCents, .currencyBritishPence, .currencyEuroCents]
        case .dataStorage: [.bytes, .bits, .yottabytes, .zettabytes, .exabytes, .petabytes, .terabytes, .gigabytes, .megabytes, .kilobytes, .yottabits, .zettabits, .exabits, .petabits, .terabits, .gigabits, .megabits, .kilobits, .yobibytes, .zebibytes, .exbibytes, .pebibytes, .tebibytes, .gibibytes, .mebibytes, .kibibytes, .yobibits, .zebibits, .exbibits, .pebibits, .tebibits, .gibibits, .mebibits, .kibibits]
        case .dataTransfer: [.bytesPerSecond, .bitsPerSecond, .yottabytesPerSecond, .zettabytesPerSecond, .exabytesPerSecond, .petabytesPerSecond, .terabytesPerSecond, .gigabytesPerSecond, .megabytesPerSecond, .kilobytesPerSecond, .yottabitsPerSecond, .zettabitsPerSecond, .exabitsPerSecond, .petabitsPerSecond, .terabitsPerSecond, .gigabitsPerSecond, .megabitsPerSecond, .kilobitsPerSecond, .yobibytesPerSecond, .zebibytesPerSecond, .exbibytesPerSecond, .pebibytesPerSecond, .tebibytesPerSecond, .gibibytesPerSecond, .mebibytesPerSecond, .kibibytesPerSecond, .yobibitsPerSecond, .zebibitsPerSecond, .exbibitsPerSecond, .pebibitsPerSecond, .tebibitsPerSecond, .gibibitsPerSecond, .mebibitsPerSecond, .kibibitsPerSecond]
        case .dispersion: [.partsPerMillion]
        case .duration: [.seconds, .minutes, .hours, .days, .weeks, .months, .years, .milliseconds, .microseconds, .nanoseconds, .picoseconds]
        case .electricCharge: [.coulombs, .megaampereHours, .kiloampereHours, .ampereHours, .milliampereHours, .microampereHours]
        case .electricCurrent: [.amperes, .megaamperes, .kiloamperes, .milliamperes, .microamperes]
        case .electricPotential: [.volts, .megavolts, .kilovolts, .millivolts, .microvolts]
        case .electricResistance: [.ohms, .megaohms, .kiloohms, .microohms]
        case .electricConductance: [.siemens, .megasiemens, .kilosiemens, .millisiemens, .microsiemens]
        case .electricalInductance: [.henrys, .megahenrys, .kilohenrys, .millihenrys, .microhenrys]
        case .electricalCapacitance: [.farads, .megafarads, .kilofarads, .millifarads, .microfarads]
        case .magneticFlux: [.webers, .megawebers, .kilowebers, .milliwebers, .microwebers]
        case .magneticFluxDensity: [.teslas, .megateslas, .kiloteslas, .milliteslas, .microteslas]
        case .energy: [.joules, .kilojoules, .megajoules, .gigajoules, .kilocalories, .calories, .britishThermalUnits, .wattMinutes, .wattSeconds, .wattHours, .kilowattHours, .megawattHours, .gigawattHours, .terawattHours]
        case .force: [.newtons, .kilonewtons, .meganewtons, .giganewtons, .micronewtons, .millinewtons, .nanonewtons, .poundals, .poundsOfForce, .ouncesOfForce]
        case .frameRate: [.framesPerSecond]
        case .frames: [.frames]
        case .frequency: [.hertz, .terahertz, .gigahertz, .megahertz, .kilohertz, .millihertz, .microhertz, .nanohertz]
        case .fuelConsumption: [.litersPerKilometer, .litersPer100Kilometers]
        case .fuelEconomy: [.kilometersPerLiter, .milesPerImperialGallon, .milesPerGallon]
        case .illuminance: [.lux]
        case .length: [.meters, .pixel, .em, .rem, .point, .megameters, .kilometers, .hectometers, .decameters, .decimeters, .centimeters, .decimeters, .millimeters, .micrometers, .nanometers, .picometers, .inches, .feet, .yards, .miles, .scandinavianMiles, .lightyears, .nauticalMiles, .fathoms, .furlongs, .parsecs]
        case .mass: [.kilograms, .grams, .decigrams, .centigrams, .milligrams, .micrograms, .nanograms, .picograms, .ounces, .pounds, .stones, .metricTons, .shortTons, .carats, .ouncesTroy, .slugs]
        case .other: []
        case .period: [.cycles]
        case .power: [.watts, .megawatts, .kilowatts, .gigawatts, .terawatts, .milliwatts, .microwatts, .nanowatts, .picowatts, .femtowatts, .horsepower]
        case .pressure: [.pascals, .atmospheres, .gigapascals, .megapascals, .kilopascals, .hectopascals, .inchesOfMercury, .bars, .millibars, .millimetersOfMercury, .poundsForcePerSquareInch, .kilopoundsForcePerSquareInch, .megapoundsForcePerSquareInch]
        case .screenDensity: [.ppi]
        case .speed: [.metersPerSecond, .kilometersPerHour, .milesPerHour, .knots, .feetPerSecond]
        case .substanceConcentraion: [.molar]
        case .temperature: [.kelvin, .celsius, .fahrenheit]
        case .torque: [.poundInches, .ounceInches, .poundFeet, .newtonMeters]
        case .volume: [.liters, .megaliters, .kiloliters, .centiliters, .deciliters, .milliliters, .microliters, .nanoliters, .cubicKilometers, .cubicMeters, .cubicCentimeters, .cubicDecimeters, .cubicMillimeters, .cubicMicrometers, .cubicNanometers, .cubicInches, .cubicFeet, .cubicYards, .cubicMiles, .bushels, .barrels, .teaspoons, .tablespoons, .fluidOunces, .cups, .pints, .quarts, .gallons, .metricCups, .acreFeet]
        }
    }
}
