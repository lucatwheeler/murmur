import Foundation
import SwiftUI

/// User preferences, backed by UserDefaults.
@Observable
final class AppSettings {
    var mode: RefineMode {
        didSet { defaults.set(mode.rawValue, forKey: Keys.mode) }
    }
    var hotkey: HotkeyChoice {
        didSet { defaults.set(hotkey.rawValue, forKey: Keys.hotkey) }
    }
    var localeIdentifier: String {
        didSet { defaults.set(localeIdentifier, forKey: Keys.locale) }
    }
    /// Play a subtle click when recording starts and stops.
    var soundEnabled: Bool {
        didSet { defaults.set(soundEnabled, forKey: Keys.sound) }
    }
    /// Learn new vocabulary automatically from corrections you make.
    var learnFromCorrections: Bool {
        didSet { defaults.set(learnFromCorrections, forKey: Keys.learn) }
    }
    /// Adapt tone to the app you're typing into.
    var appAwareFormatting: Bool {
        didSet { defaults.set(appAwareFormatting, forKey: Keys.appAware) }
    }
    /// Keep a local record of dictations.
    var keepHistory: Bool {
        didSet { defaults.set(keepHistory, forKey: Keys.history) }
    }
    /// Ask, per meeting, whether to transcribe the user's side.
    var offerMeetingTranscription: Bool {
        didSet { defaults.set(offerMeetingTranscription, forKey: Keys.meetings) }
    }

    var locale: Locale { Locale(identifier: localeIdentifier) }

    private let defaults: UserDefaults

    private enum Keys {
        static let mode = "refineMode"
        static let hotkey = "hotkey"
        static let locale = "locale"
        static let sound = "soundEnabled"
        static let learn = "learnFromCorrections"
        static let appAware = "appAwareFormatting"
        static let history = "keepHistory"
        static let meetings = "offerMeetingTranscription"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.mode = RefineMode(rawValue: defaults.string(forKey: Keys.mode) ?? "") ?? .light
        self.hotkey = HotkeyChoice(rawValue: defaults.string(forKey: Keys.hotkey) ?? "") ?? .fn
        self.localeIdentifier = defaults.string(forKey: Keys.locale) ?? Locale.current.identifier
        self.soundEnabled = defaults.object(forKey: Keys.sound) as? Bool ?? true
        self.learnFromCorrections = defaults.object(forKey: Keys.learn) as? Bool ?? true
        self.appAwareFormatting = defaults.object(forKey: Keys.appAware) as? Bool ?? true
        self.keepHistory = defaults.object(forKey: Keys.history) as? Bool ?? true
        self.offerMeetingTranscription = defaults.object(forKey: Keys.meetings) as? Bool ?? true
    }
}
