import Foundation

/// A number, a unit, "in" or "to", and another unit of the same kind.
enum Conversion {
    // A built-in unit can be a private subclass. Compare the declared kinds.
    private typealias Entry = (kind: Dimension.Type, converter: UnitConverter, names: (String, String)?)
    private static let units: [String: Entry] = {
        var all: [String: Entry] = [:]
        func add<T: Dimension>(_ u: T, _ names: String, _ forms: (String, String)? = nil) {
            for name in names.split(separator: "|") { all[String(name)] = (T.self, u.converter, forms) }
        }
        func named<T: Dimension>(_ u: T, _ symbol: String, _ name: String) {
            add(u, symbol)
            let plural = name.hasSuffix("foot") ? String(name.dropLast(4)) + "feet" : name.hasSuffix("inch") ? name + "es" : name + "s"
            add(u, name + "|" + plural, (name, plural))
        }
        named(UnitLength.kilometers, "km", "kilometer")
        named(UnitLength.meters, "m", "meter")
        named(UnitLength.centimeters, "cm", "centimeter")
        named(UnitLength.millimeters, "mm", "millimeter")
        named(UnitLength.micrometers, "µm|um", "micrometer")
        named(UnitLength.nanometers, "nm", "nanometer")
        named(UnitLength.miles, "mi", "mile")
        named(UnitLength.nauticalMiles, "nmi", "nautical mile")
        named(UnitLength.yards, "yd|yds", "yard")
        named(UnitLength.feet, "ft|′|'", "foot")
        named(UnitLength.inches, "in|″|\"", "inch")

        named(UnitMass.kilograms, "kg|kgs", "kilogram")
        named(UnitMass.grams, "g", "gram")
        named(UnitMass.milligrams, "mg", "milligram")
        named(UnitMass.micrograms, "µg|mcg|ug", "microgram")
        named(UnitMass(symbol: "lb", converter: UnitConverterLinear(coefficient: 0.45359237)), "lb|lbs", "pound")
        named(UnitMass(symbol: "oz", converter: UnitConverterLinear(coefficient: 0.45359237 / 16)), "oz", "ounce")
        named(UnitMass(symbol: "st", converter: UnitConverterLinear(coefficient: 0.45359237 * 14)), "st", "stone")
        named(UnitMass.metricTons, "t|metric ton|metric tons", "tonne")
        named(UnitMass.shortTons, "ton|tons", "short ton")

        add(UnitTemperature.celsius, "c|°c|celsius|centigrade", ("°C", "°C"))
        add(UnitTemperature.fahrenheit, "f|°f|fahrenheit", ("°F", "°F"))
        add(UnitTemperature.kelvin, "k|kelvin|kelvins", ("K", "K"))

        named(UnitVolume.liters, "l", "liter")
        named(UnitVolume.milliliters, "ml|cc|cm³|cm3|cm^3", "milliliter")
        named(UnitVolume.centiliters, "cl", "centiliter")
        named(UnitVolume.cubicMeters, "m³|m3|m^3", "cubic meter")
        named(UnitVolume.gallons, "gal|us gal|us gallon|us gallons", "gallon")
        named(UnitVolume.imperialGallons, "imp gal|uk gal", "imperial gallon")
        named(UnitVolume.quarts, "qt", "quart")
        named(UnitVolume.pints, "pt", "pint")
        named(UnitVolume.cups, "cup", "cup")
        named(UnitVolume.fluidOunces, "fl oz|floz", "fluid ounce")
        named(UnitVolume.tablespoons, "tbsp", "tablespoon")
        named(UnitVolume.teaspoons, "tsp", "teaspoon")

        func square(_ u: UnitArea, _ symbol: String, _ name: String) {
            named(u, "\(symbol)²|\(symbol)2|\(symbol)^2|sq \(symbol)|sq. \(symbol)|sq\(symbol)", "square " + name)
        }
        square(.squareKilometers, "km", "kilometer")
        square(.squareMeters, "m", "meter")
        square(.squareCentimeters, "cm", "centimeter")
        square(.squareMillimeters, "mm", "millimeter")
        square(.squareMiles, "mi", "mile")
        square(.squareYards, "yd", "yard")
        square(.squareFeet, "ft", "foot")
        square(.squareInches, "in", "inch")
        named(UnitArea.hectares, "ha", "hectare")
        named(UnitArea.acres, "ac", "acre")

        add(UnitSpeed(symbol: "km/h", converter: UnitConverterLinear(coefficient: 1 / 3.6)), "km/h|kph|kmh|kilometer per hour|kilometers per hour")
        add(UnitSpeed(symbol: "mph", converter: UnitConverterLinear(coefficient: 0.44704)), "mph|mi/h|mile per hour|miles per hour")
        add(UnitSpeed.metersPerSecond, "m/s|mps|meter per second|meters per second")
        named(UnitSpeed.knots, "kn|kt|kts", "knot")
        named(UnitDuration.milliseconds, "ms", "millisecond")
        named(UnitDuration.seconds, "s|sec|secs", "second")
        named(UnitDuration.minutes, "min|mins", "minute")
        named(UnitDuration.hours, "h|hr|hrs", "hour")
        named(UnitDuration(symbol: "d", converter: UnitConverterLinear(coefficient: 86400)), "d", "day")
        named(UnitDuration(symbol: "wk", converter: UnitConverterLinear(coefficient: 604800)), "wk", "week")

        // Lowercase gb means gigabytes. Spell out bits to distinguish them.
        for (i, prefix) in ["", "kilo", "mega", "giga", "tera", "peta"].enumerated() {
            for binary in [false, true] where i > 0 || !binary {
                let name = binary ? ["", "kibi", "mebi", "gibi", "tebi", "pebi"][i] : prefix
                let symbol = String(prefix.prefix(1)) + (binary ? "i" : "")
                let scale = pow(binary ? 1024.0 : 1000.0, Double(i))
                for bits in [false, true] {
                    let short = symbol + (bits ? "bit" : "b")
                    let u = UnitInformationStorage(symbol: short, converter: UnitConverterLinear(coefficient: scale * (bits ? 1 : 8)))
                    named(u, short, name + (bits ? "bit" : "byte"))
                }
            }
        }
        named(UnitEnergy.joules, "j", "joule")
        named(UnitEnergy.kilojoules, "kj", "kilojoule")
        named(UnitEnergy.calories, "cal", "calorie")
        named(UnitEnergy.kilocalories, "kcal", "kilocalorie")
        named(UnitEnergy.kilowattHours, "kwh|kw h", "kilowatt hour")
        named(UnitEnergy(symbol: "Wh", converter: UnitConverterLinear(coefficient: 3600)), "wh", "watt hour")
        named(UnitPressure.newtonsPerMetersSquared, "pa", "pascal")
        named(UnitPressure.kilopascals, "kpa", "kilopascal")
        named(UnitPressure.megapascals, "mpa", "megapascal")
        named(UnitPressure.hectopascals, "hpa", "hectopascal")
        named(UnitPressure.bars, "bar", "bar")
        named(UnitPressure.millibars, "mbar", "millibar")
        add(UnitPressure.poundsForcePerSquareInch, "psi|pound per square inch|pounds per square inch")
        add(UnitPressure.millimetersOfMercury, "mmhg|mm hg")
        named(UnitPressure(symbol: "atm", converter: UnitConverterLinear(coefficient: 101325)), "atm", "atmosphere")
        return all
    }()

    static func result(_ query: String) -> String? {
        let number = query.prefix { "0123456789.+-−".contains($0) }
        guard !number.isEmpty, let x = Double(number.replacingOccurrences(of: "−", with: "-")), x.isFinite else { return nil }
        let words = query.dropFirst(number.count).split(whereSeparator: \.isWhitespace)
        guard words.count >= 3, let i = words.dropFirst().dropLast().lastIndex(where: { ["in", "to"].contains($0.lowercased()) }) else { return nil }
        func unit(_ name: String) -> Entry? {
            let key = name.lowercased().replacingOccurrences(of: "metre", with: "meter").replacingOccurrences(of: "litre", with: "liter")
            if key.hasPrefix("degrees ") || key.hasPrefix("degree ") {
                let u = units[key.split(separator: " ").dropFirst().joined(separator: " ")]
                return u?.kind == UnitTemperature.self ? u : nil
            }
            return units[key]
        }
        let target = words[(i + 1)...].joined(separator: " ")
        guard let a = unit(words[..<i].joined(separator: " ")), let b = unit(target), a.kind == b.kind else { return nil }
        var v = b.converter.value(fromBaseUnitValue: a.converter.baseUnitValue(fromValue: x))
        if a.kind == UnitTemperature.self && abs(v) < 1e-10 { v = 0 }
        guard v.isFinite, let text = Calculator.format(v, digits: v == v.rounded() ? 12 : 9) else { return nil }
        if let (one, many) = b.names {
            let label = text == "1" || text == "-1" ? one : many
            if target.lowercased().contains("metre") { return text + " " + label.replacingOccurrences(of: "meter", with: "metre") }
            if target.lowercased().contains("litre") { return text + " " + label.replacingOccurrences(of: "liter", with: "litre") }
            return text + " " + label
        }
        return text + " " + target
    }
}
