import AVFoundation
import Foundation
import Network
import UIKit

/// Dziennik połączenia: rozłączenia, ponowne łączenie, zmiana sieci, przerwy w dźwięku i zmiana wyjścia.
/// Zdarzenia czekają w telefonie i idą do serwera przy najbliższym zgłoszeniu (/api/native/beat) – także te
/// sprzed zerwania połączenia. Serwer zapisuje je w swoim dzienniku z imieniem osoby.
@MainActor
enum IkLog {
    private static let maxQueued = 40 // zapytanie do serwera ma limit rozmiaru
    private static var queue: [[String: Any]] = []
    private static var started = false
    private static var monitor: NWPathMonitor?
    private static var lastNet = ""
    private static let device = "iPhone, iOS \(UIDevice.current.systemVersion)"

    static func add(_ m: String) {
        NSLog("[ik] \(m)")
        queue.append(["ts": Int(Date().timeIntervalSince1970 * 1000), "m": String(m.prefix(200)), "dev": device])
        if queue.count > maxQueued { queue.removeFirst(queue.count - maxQueued) }
    }

    static func take() -> [[String: Any]] { defer { queue = [] }; return queue }

    /// Nie udało się wysłać – zdarzenia wracają na początek kolejki.
    static func putBack(_ q: [[String: Any]]) { queue = Array((q + queue).suffix(maxQueued)) }

    static func start() {
        guard !started else { return }
        started = true
        let m = NWPathMonitor()
        m.pathUpdateHandler = { path in
            let d = describe(path)
            Task { @MainActor in
                guard d != lastNet else { return }
                lastNet = d
                add("sieć: \(d)")
            }
        }
        m.start(queue: DispatchQueue(label: "ik.net"))
        monitor = m
        let nc = NotificationCenter.default
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { n in
            let type = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap { AVAudioSession.InterruptionType(rawValue: $0) }
            Task { @MainActor in
                add(type == .began ? "dźwięk przerwany przez system (połączenie telefoniczne, Siri, alarm albo inna aplikacja)" : "koniec przerwy w dźwięku")
            }
        }
        nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in add("system uruchomił ponownie usługi dźwięku") }
        }
    }

    private nonisolated static func describe(_ p: NWPath) -> String {
        guard p.status == .satisfied else { return "brak połączenia z siecią" }
        var s = p.usesInterfaceType(.wifi) ? "Wi-Fi" : p.usesInterfaceType(.cellular) ? "dane komórkowe" : p.usesInterfaceType(.wiredEthernet) ? "kabel" : "inna"
        if p.isConstrained { s += ", tryb niskiego zużycia danych" }
        return s
    }

    static func reason(_ r: AVAudioSession.RouteChangeReason?) -> String {
        switch r {
        case .newDeviceAvailable: return "nowe urządzenie"
        case .oldDeviceUnavailable: return "urządzenie rozłączone"
        case .categoryChange: return "zmiana trybu dźwięku"
        case .override: return "przełączenie przez aplikację"
        case .wakeFromSleep: return "wybudzenie"
        case .noSuitableRouteForCategory: return "brak pasującego wyjścia"
        case .routeConfigurationChange: return "zmiana konfiguracji"
        default: return "inna"
        }
    }
}
