import Foundation

enum PlayerPreferences {
    static func register() {
        let defaults = AppPreferences.defaults
        if !defaults.bool(forKey: "migratedPrefs24") {
            for key in ["lyricWeight", "listeningHistory", "statsPeriod",
                        "lyricBalance", "animatedCovers", "artworkBlacklist", "artistSeparators",
                        "appearance", "animatedBackground", "showVolume", "playerCorner", "lyricBlur"] {
                defaults.removeObject(forKey: key)
            }
            defaults.set(true, forKey: "migratedPrefs24")
        }
        defaults.register(defaults: [
            "showTranslation": true,
            "autoScanMusic": true,
            "excludeShort": false,
            "fadePlayback": true,
            "hapticFeedback": true,
            "systemDecoderOnly": false,
            "sleepFade": 5.0,
            "songSort": "标题",
            "sortDescending": false
        ])
    }
}
