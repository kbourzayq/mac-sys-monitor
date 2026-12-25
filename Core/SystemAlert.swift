/// Something worth interrupting for, most urgent first.
public enum SystemAlert: CaseIterable, Sendable {
    case hot, memory, cpuBusy

    /// Only what macOS itself calls a problem, plus a CPU that stays busy: a short burst is normal.
    public static func active(in snapshot: SystemSnapshot, history: [HistoryPoint]) -> [SystemAlert] {
        allCases.filter { alert in
            switch alert {
            case .hot: snapshot.thermal.value == .serious || snapshot.thermal.value == .critical
            case .memory: snapshot.pressure.value.map { $0 != .normal } ?? false
            case .cpuBusy: isBusy(history)
            }
        }
    }

    /// Above 90 % for the whole last minute. A missing reading or a pause starts the minute again.
    private static func isBusy(_ history: [HistoryPoint]) -> Bool {
        guard history.count > 2, let first = history.first, let last = history.last,
              // Allows for one refresh and a half, since a reading rarely lands exactly a minute ago.
              last.time - first.time >= Store.historyLength - (last.time - history[history.count - 2].time) * 1.5,
              history.allSatisfy({ ($0.cpu ?? 0) > 0.9 }) else { return false }
        return Store.segments(history, \.cpu).count == 1
    }
}
