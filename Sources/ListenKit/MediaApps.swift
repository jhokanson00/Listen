import Foundation

/// Apps that play music, podcasts or video and answer the keyboard's Play/Pause key.
/// Other apps that keep an audio output open (volume tools, mic mixers, call apps) are
/// ignored, so Listen never presses Play/Pause because of them.
public enum MediaApps {
    public static func isMedia(bundleID: String?) -> Bool {
        guard let id = bundleID?.lowercased() else { return false }
        return prefixes.contains { id == $0 || id.hasPrefix($0 + ".") }
    }

    static let prefixes = [
        // Browsers (web players such as Spotify, YouTube, SoundCloud, Netflix).
        "com.google.chrome", "com.apple.safari", "com.apple.webkit", "org.mozilla.firefox",
        "com.microsoft.edgemac", "com.brave.browser", "company.thebrowser.browser",
        "com.operasoftware.opera", "com.vivaldi.vivaldi", "app.zen-browser.zen",
        // Music, podcasts and video apps.
        "com.spotify.client", "com.apple.music", "com.apple.podcasts", "com.apple.tv",
        "com.apple.quicktimeplayerx", "org.videolan.vlc", "com.colliderli.iina",
        "com.tidal.desktop", "com.amazon.music", "com.pandora.desktop", "com.deezer.deezer-desktop",
        "fm.overcast.overcast", "au.com.shiftyjelly.pocketcasts", "com.plexapp.plexamp",
        "com.audible.mac", "com.sindresorhus.youtube-music",
    ]
}
