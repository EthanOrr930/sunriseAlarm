//
//  AudioManager.swift
//  SunriseAlarm
//
//  Manages local audio preview playback
//

import Foundation
import AVFoundation

@Observable
class AudioManager: NSObject {
    static let shared = AudioManager()

    var isPlaying: Bool = false
    var currentTone: AlarmTone?

    private var audioPlayer: AVAudioPlayer?

    private override init() {
        super.init()
        setupAudioSession()
    }

    private func setupAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            print("AudioManager: Failed to set up audio session: \(error)")
        }
    }

    // MARK: - Preview Playback

    /// Play a tone preview locally in the app
    func playPreview(tone: AlarmTone) {
        stopPreview()

        guard let url = tone.audioFileURL else {
            print("AudioManager: No audio file for tone \(tone.displayName)")
            return
        }

        do {
            audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer?.delegate = self
            audioPlayer?.numberOfLoops = 0  // Play once for preview
            audioPlayer?.volume = 0.7
            audioPlayer?.play()

            isPlaying = true
            currentTone = tone

            // Auto-stop after 5 seconds for preview
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                if self?.currentTone == tone {
                    self?.stopPreview()
                }
            }
        } catch {
            print("AudioManager: Failed to play preview: \(error)")
        }
    }

    /// Stop any current preview playback
    func stopPreview() {
        audioPlayer?.stop()
        audioPlayer = nil
        isPlaying = false
        currentTone = nil
    }
}

// MARK: - AVAudioPlayerDelegate
extension AudioManager: AVAudioPlayerDelegate {
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        isPlaying = false
        currentTone = nil
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        print("AudioManager: Decode error: \(error?.localizedDescription ?? "unknown")")
        isPlaying = false
        currentTone = nil
    }
}
