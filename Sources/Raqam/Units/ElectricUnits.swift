extension UnitRelations {
    /// Electricity counts in hours unless a time is in seconds: `100 W * 30 min` = 50 Wh, `500 mA * 3 hours` = 1,500 mAh, `3000 mAh / 500 mA` =
    /// 6 hours, `1 kWh / 30 min` = 2 kW, `5 Ah * 12 V` = 60 Wh, `60 Wh / 12 V` = 5 Ah, but `100 W * 30 s` = 3,000 J.
    static func hourly(_ operation: Operation, _ lhs: UnitIdentifier, _ rhs: UnitIdentifier) -> UnitIdentifier? {
        let (a, b) = (lhs.unitType, rhs.unitType)
        switch operation {
        case .product:
            if a == .electricCharge, b == .electricPotential { return perHour[lhs] == nil ? nil : .wattHours }
            if a == .electricPotential, b == .electricCharge { return perHour[rhs] == nil ? nil : .wattHours }
            guard a == .duration || b == .duration, case let (flow, time) = a == .duration ? (rhs, lhs) : (lhs, rhs), !shortTimes.contains(time) else { return nil }
            return overHours[flow] ?? (flow.unitType == .power ? .wattHours : nil)
        case .quotient:
            guard let flow = perHour[lhs] else { return nil }
            if b == .duration { return flow }
            if b == flow.unitType { return .hours }
            return a == .energy && b == .electricPotential ? .ampereHours : nil
        }
    }

    private static let shortTimes: Set<UnitIdentifier> = [.seconds, .milliseconds, .microseconds, .nanoseconds, .picoseconds]

    private static let overHours: [UnitIdentifier: UnitIdentifier] = [
        .watts: .wattHours, .kilowatts: .kilowattHours, .megawatts: .megawattHours, .gigawatts: .gigawattHours, .terawatts: .terawattHours,
        .amperes: .ampereHours, .milliamperes: .milliampereHours, .microamperes: .microampereHours, .kiloamperes: .kiloampereHours, .megaamperes: .megaampereHours,
    ]

    private static let perHour = Dictionary(uniqueKeysWithValues: overHours.map { ($1, $0) })
}
