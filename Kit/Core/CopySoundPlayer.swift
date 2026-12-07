import AVFoundation

/// Plays the four bundled copy-feedback MP3s, reusing prepared players across copies.
@MainActor
final class CopySoundPlayer {
    private var players: [CopySoundEffect: AVAudioPlayer] = [:]

    func play(_ effect: CopySoundEffect) {
        let player: AVAudioPlayer
        if let cached = players[effect] {
            player = cached
        } else {
            guard let url = Bundle.main.url(forResource: effect.resourceName, withExtension: "mp3"),
                let created = try? AVAudioPlayer(contentsOf: url)
            else { return }
            created.volume = 0.85
            created.prepareToPlay()
            players[effect] = created
            player = created
        }
        player.currentTime = 0
        player.play()
    }
}
