import Foundation
import Testing
@testable import MonitorCore

@Suite struct PreferencesTests {
    private func decode(_ json: String) throws -> Preferences { try JSONDecoder().decode(Preferences.self, from: Data(json.utf8)) }

    @Test @MainActor func areRememberedByTheNextLaunch() throws {
        let name = "io.github.kbourzayq.macsysmonitor.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = Store(defaults: defaults)
        #expect(store.preferences == Preferences())
        store.preferences.show(.fan, true)
        store.preferences.refresh = 5
        store.preferences.appearance = .dark
        store.preferences.notices = [.cpu]
        store.preferences.busyMinutes = 10
        store.preferences.diskLimit = 50
        store.preferences.place = .notch
        store.preferences.show(PanelPage.dev, false)
        #expect(Store(defaults: defaults).preferences == store.preferences)
        #expect(store.preferences.menuBar == [.cpu, .memory, .fan])
    }

    @Test func alwaysKeepOneMenuBarItem() throws {
        var preferences = Preferences()
        preferences.show(.cpu, false)
        preferences.show(.memory, false)
        #expect(preferences.menuBar == [.memory])
        #expect(try decode(#"{"menuBar": []}"#).menuBar == [.cpu, .memory])
    }

    @Test func hidesPagesButNeverTheSystemPage() throws {
        var preferences = Preferences()
        PanelPage.allCases.forEach { preferences.show($0, false) }
        #expect(preferences.hiddenPages == Set(PanelPage.allCases).subtracting([.system]))
        preferences.show(PanelPage.disk, true)
        #expect(!preferences.hiddenPages.contains(.disk))
        #expect(try decode(#"{"hiddenPages": ["System", "Dev"]}"#).hiddenPages == [.dev])
        #expect(try decode("{}").hiddenPages.isEmpty, "saved by an older version")
    }

    @Test func aDamagedSettingDoesNotResetTheOthers() throws {
        let preferences = try decode(#"{"usesBits": true, "refresh": 0, "appearance": "pink", "notices": ["rain"], "temperatureLimit": 20, "busyMinutes": 0, "diskLimit": 3, "place": "Moon", "menuBar": ["clock"], "hiddenPages": ["Moon"]}"#)
        var expected = Preferences()
        expected.usesBits = true
        #expect(preferences == expected)
    }
}

@Test func formatsChosenUnits() {
    #expect(Format.speedText(0, inBits: true) == "0 Mbps")
    #expect(Format.speedText(1000, inBits: true) == "<\(Format.decimal(0.1, places: 1)) Mbps")
    #expect(Format.speedText(1_250_000, inBits: true) == "\(Format.decimal(10, places: 1)) Mbps")
    #expect(Format.speedText(200_000_000, inBits: true) == "\(Format.decimal(1.6, places: 1)) Gbps")
    #expect(Format.degrees(43, inFahrenheit: false) == "43°")
    #expect(Format.degrees(43, inFahrenheit: true) == "109°")
}
