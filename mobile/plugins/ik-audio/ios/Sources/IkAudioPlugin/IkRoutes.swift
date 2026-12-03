import AVFoundation
import AVKit
import Foundation
import LiveKit
import UIKit

/// Wybór mikrofonu i wyjścia dźwięku na iPhonie.
/// - Mikrofon: lista wejść sesji dźwięku (wbudowany, słuchawki przewodowe, Bluetooth, USB) – `setPreferredInput`.
///   Wybór zapamiętany w telefonie i nakładany ponownie, gdy urządzenie wróci (np. słuchawki Bluetooth połączą się znowu).
/// - Wyjście: iOS nie pozwala aplikacji wybrać dowolnego wyjścia z listy. Aplikacja może tylko zdecydować, czy bez
///   słuchawek gra głośnik czy słuchawka przy uchu, a resztę (AirPlay, inne słuchawki Bluetooth) wybiera się
///   w systemowym oknie wyboru – to samo co ikona AirPlay w Centrum sterowania.
@MainActor
enum IkRoutes {
    private static let micKey = "ik.micUid", spkKey = "ik.speaker"
    static var emit: ((String, [String: Any]) -> Void)?
    private static var observing = false
    private static var picker: AVRoutePickerView?

    /// Zapamiętany mikrofon (UID portu); pusty = automatycznie (jak wybierze iOS).
    static var micUid: String {
        get { UserDefaults.standard.string(forKey: micKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: micKey) }
    }

    /// Bez słuchawek: głośnik (domyślnie) albo słuchawka przy uchu.
    static var speaker: Bool {
        get { UserDefaults.standard.object(forKey: spkKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: spkKey) }
    }

    static func start() {
        AudioManager.shared.isSpeakerOutputPreferred = speaker
        applyMic()
        guard !observing else { return }
        observing = true
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { n in
            let reason = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap { AVAudioSession.RouteChangeReason(rawValue: $0) }
            Task { @MainActor in
                // nowe urządzenie albo zmiana kategorii (LiveKit przestawia sesję przy starcie mikrofonu) – wybrany mikrofon nakładamy ponownie
                if reason == .newDeviceAvailable || reason == .categoryChange || reason == .routeConfigurationChange { applyMic() }
                emit?("devices", state())
            }
        }
    }

    /// Nakłada zapamiętany mikrofon, jeśli jest dostępny i nie jest już używany. Brak urządzenia = iOS wybiera sam.
    static func applyMic() {
        let s = AVAudioSession.sharedInstance()
        let uid = micUid
        guard s.category == .playAndRecord else { return } // lista wejść ma sens tylko w trybie nagrywania
        if uid.isEmpty {
            if s.preferredInput != nil { try? s.setPreferredInput(nil) }
            return
        }
        // już ustawione – nie ustawiamy ponownie (zmiana trasy wywołuje powiadomienie, które wróciłoby tutaj)
        if s.preferredInput?.uid == uid { return }
        guard let port = s.availableInputs?.first(where: { $0.uid == uid }) else { return }
        do { try s.setPreferredInput(port) } catch { NSLog("[ik] wybór mikrofonu: \(error)") }
    }

    static func setSpeaker(_ on: Bool) {
        speaker = on
        AudioManager.shared.isSpeakerOutputPreferred = on
        let s = AVAudioSession.sharedInstance()
        // „jakość muzyczna” ustawia sesję sama (bez LiveKit) – tam przełączamy głośnik ręcznie
        if !AudioManager.shared.audioSession.isAutomaticConfigurationEnabled, s.category == .playAndRecord {
            var o = s.categoryOptions
            if on { o.insert(.defaultToSpeaker) } else { o.remove(.defaultToSpeaker) }
            try? s.setCategory(.playAndRecord, mode: s.mode, options: o)
        }
    }

    private static func kind(_ t: AVAudioSession.Port) -> String {
        switch t {
        case .builtInMic: return "builtin"
        case .headsetMic: return "wired"
        case .bluetoothHFP: return "bluetooth"
        case .usbAudio: return "usb"
        case .carAudio: return "car"
        default: return "other"
        }
    }

    private static func outName(_ p: AVAudioSessionPortDescription) -> String {
        switch p.portType {
        case .builtInSpeaker: return "Głośnik telefonu"
        case .builtInReceiver: return "Słuchawka przy uchu"
        default: return p.portName
        }
    }

    static func state() -> [String: Any] {
        let s = AVAudioSession.sharedInstance()
        let ins: [[String: Any]] = (s.availableInputs ?? []).map { p in
            ["id": p.uid, "name": p.portType == .builtInMic ? "Mikrofon telefonu" : p.portName, "kind": kind(p.portType)]
        }
        return [
            "platform": "ios",
            "inputs": ins,
            "micId": micUid,
            "currentMic": s.currentRoute.inputs.first?.uid ?? "",
            "currentMicName": s.currentRoute.inputs.first.map { $0.portType == .builtInMic ? "Mikrofon telefonu" : $0.portName } ?? "",
            "output": speaker ? "speaker" : "receiver",
            "currentOut": s.currentRoute.outputs.map(outName).joined(separator: ", "),
            "canPick": true,
        ]
    }

    /// Systemowe okno wyboru wyjścia (AirPlay / Bluetooth). iOS nie ma do tego funkcji – „naciskamy” przycisk
    /// AVRoutePickerView, tak jak robią to inne aplikacje do rozmów.
    static func showPicker(in view: UIView?) -> Bool {
        guard let view else { return false }
        let p = picker ?? AVRoutePickerView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        picker = p
        p.alpha = 0.011 // niewidoczny, ale „na ekranie” – całkiem ukryty nie otwiera okna
        p.prioritizesVideoDevices = false
        if p.superview !== view { view.addSubview(p) }
        guard let b = p.subviews.compactMap({ $0 as? UIButton }).first else { return false }
        b.sendActions(for: .touchUpInside)
        return true
    }
}
