import Foundation

public enum MenuBarItem: String, Codable, CaseIterable, Sendable {
    case cpu, memory, network, temperature, fan, power
}

/// What the user chose in Settings. Saved as one value.
public struct Preferences: Codable, Equatable, Sendable {
    public enum Appearance: String, Codable, CaseIterable, Sendable { case system, light, dark }

    public enum Place: String, Codable, CaseIterable, Sendable { case menuBar = "Menu bar", notch = "Notch", both = "Both" }

    /// Where the app shows itself. Without a notch, always in the menu bar.
    public var place = Place.menuBar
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
    /// The hidden ones are saved, so a page added later shows by itself. Never holds the System page: the panel opens there.
    public private(set) var hiddenPages: Set<PanelPage> = []
    /// The alerts that send a notification.
    public var notices: Set<Notice> = []
    /// Celsius.
    public var temperatureLimit = 95
    public var busyMinutes = 5
    /// Free space, in GB.
    public var diskLimit = 25

    public static let refreshChoices = [1, 2, 5]
    public static let temperatureChoices = [90, 95, 100]
    public static let busyChoices = [1, 5, 10]
    public static let diskChoices = [10, 25, 50]
    static let key = "preferences"

    public init() {}

    public mutating func show(_ item: MenuBarItem, _ isShown: Bool) {
        if isShown { menuBar.insert(item) } else if menuBar != [item] { menuBar.remove(item) }
    }

    public mutating func show(_ page: PanelPage, _ isShown: Bool) {
        if isShown { hiddenPages.remove(page) } else if page != .system { hiddenPages.insert(page) }
    }

    /// Each setting falls back on its own, so one that is missing or damaged doesn't reset the others.
    public init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) { value = (try? saved.decode(T.self, forKey: key)) ?? value }
        read(.place, &place)
        read(.menuBar, &menuBar)
        read(.showsCoreBars, &showsCoreBars)
        read(.showsMemoryPie, &showsMemoryPie)
        read(.hasColorfulIcons, &hasColorfulIcons)
        read(.refresh, &refresh)
        read(.usesFahrenheit, &usesFahrenheit)
        read(.usesBits, &usesBits)
        read(.appearance, &appearance)
        read(.hiddenPages, &hiddenPages)
        read(.notices, &notices)
        read(.temperatureLimit, &temperatureLimit)
        read(.busyMinutes, &busyMinutes)
        read(.diskLimit, &diskLimit)
        hiddenPages.remove(.system)
        if menuBar.isEmpty { menuBar = Preferences().menuBar }
        if !Self.refreshChoices.contains(refresh) { refresh = Preferences().refresh }
        if !Self.temperatureChoices.contains(temperatureLimit) { temperatureLimit = Preferences().temperatureLimit }
        if !Self.busyChoices.contains(busyMinutes) { busyMinutes = Preferences().busyMinutes }
        if !Self.diskChoices.contains(diskLimit) { diskLimit = Preferences().diskLimit }
    }

    static func load(from defaults: UserDefaults) -> Preferences {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
    }

    func save(to defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }
}
