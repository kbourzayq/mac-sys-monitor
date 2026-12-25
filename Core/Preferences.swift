import Foundation

public enum MenuBarItem: String, Codable, CaseIterable, Sendable {
    case cpu, memory, network, temperature, fan, power
}

/// What the user chose in Settings. Saved as one value.
public struct Preferences: Codable, Equatable, Sendable {
    public enum Appearance: String, Codable, CaseIterable, Sendable { case system, light, dark }

    /// Never empty: without an icon there would be nothing left to click.
    public private(set) var menuBar: Set<MenuBarItem> = [.cpu, .memory]
    public var showsCoreBars = false
    public var showsMemoryPie = false
    public var hasColorfulIcons = true
    /// Seconds.
    public var refresh = 2
    public var usesFahrenheit = false
    public var usesBits = false
    public var appearance = Appearance.system

    public static let refreshChoices = [1, 2, 5]
    static let key = "preferences"

    public init() {}

    public mutating func show(_ item: MenuBarItem, _ isShown: Bool) {
        if isShown { menuBar.insert(item) } else if menuBar != [item] { menuBar.remove(item) }
    }

    /// Each setting falls back on its own, so one that is missing or damaged doesn't reset the others.
    public init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { value = (try? saved.decode(T.self, forKey: key)) ?? value }
        read(.menuBar, &menuBar)
        read(.showsCoreBars, &showsCoreBars)
        read(.showsMemoryPie, &showsMemoryPie)
        read(.hasColorfulIcons, &hasColorfulIcons)
        read(.refresh, &refresh)
        read(.usesFahrenheit, &usesFahrenheit)
        read(.usesBits, &usesBits)
        read(.appearance, &appearance)
        if menuBar.isEmpty { menuBar = Preferences().menuBar }
        if !Self.refreshChoices.contains(refresh) { refresh = Preferences().refresh }
    }

    static func load(from defaults: UserDefaults) -> Preferences {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
    }

    func save(to defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}
