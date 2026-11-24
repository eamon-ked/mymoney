//
//  RedesignListen.swift
//  Nokael Money
//
//  Listen: reads a screen's words out loud with the iPhone's own voice, for
//  people who understand English better by ear than on the page. Nothing
//  leaves the phone. And the how-to videos that Help topics can play.
//

import AVFoundation
import AVKit
import SwiftUI

extension Redesign {
    /// One voice for the whole app, so starting a new Listen stops the last one
    @MainActor @Observable final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
        static let shared = Speaker()

        /// What is being read now, so only that button shows Stop
        private(set) var speaking: String?
        private let synth = AVSpeechSynthesizer()

        override private init() {
            super.init()
            synth.delegate = self
        }

        func toggle(_ text: String) {
            if speaking == text { stop(); return }
            stop()
            // Plays with the ring switch on silent too: they tapped Listen to hear it
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try? AVAudioSession.sharedInstance().setActive(true)
            let line = AVSpeechUtterance(string: text)
            line.voice = Self.voice
            line.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
            line.postUtteranceDelay = 0.1
            speaking = text
            synth.speak(line)
        }

        func stop() {
            if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
            finished()
        }

        /// The phone's English voice for its region (en-GB, en-IN, en-AU…), else the default English one
        private static var voice: AVSpeechSynthesisVoice? {
            let code = AVSpeechSynthesisVoice.currentLanguageCode()
            return code.hasPrefix("en") ? AVSpeechSynthesisVoice(language: code) : AVSpeechSynthesisVoice(language: "en-US")
        }

        private func finished() {
            speaking = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }

        nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
            Task { @MainActor in if !self.synth.isSpeaking { self.finished() } }
        }

        nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
            Task { @MainActor in if !self.synth.isSpeaking { self.finished() } }
        }
    }

    /// "Listen" with a speaker icon; tap again to stop
    struct ListenButton: View {
        let text: String
        var label = "Listen"
        private var speaker: Speaker { .shared }

        var body: some View {
            let on = speaker.speaking == text
            Button { speaker.toggle(text) } label: {
                Label(on ? "Stop" : label, systemImage: on ? "stop.circle.fill" : "speaker.wave.2.fill")
                    .labelStyle(TightLabel())
                    .rdText(.captionStrong)
                    .padding(.horizontal, 12).frame(minHeight: 36)
                    .background(Theme.primary.opacity(0.1), in: Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.primary)
            .accessibilityLabel(on ? "Stop reading" : "Read this out loud")
            .accessibilityIdentifier("listen")
            .onDisappear { if speaker.speaking == text { speaker.stop() } }
        }
    }

    /// Steps written as "1. …", so they're read out as a list, with a pause after each
    static func spoken(title: String, steps: [String], tip: String?) -> String {
        var parts = [title + "."]
        for (i, step) in steps.enumerated() { parts.append("Step \(i + 1). \(step)") }
        if let tip { parts.append("Tip. \(tip)") }
        return parts.joined(separator: "\n")
    }

    /// The how-to video for a Help topic, when there is one in the app
    enum GuideVideo {
        static let files = [
            "expense": "1-add-an-expense",
            "safe": "2-safe-to-spend",
            "budget": "3-plan-your-budget",
            "bills": "4-add-a-bill",
            "import": "5-import-a-statement",
        ]

        static func url(for topicId: String) -> URL? {
            files[topicId].flatMap { Bundle.main.url(forResource: $0, withExtension: "mp4") }
        }
    }

    /// "Watch how", which plays the topic's video full screen
    struct WatchButton: View {
        let url: URL
        @State private var playing = false

        var body: some View {
            Button { playing = true } label: {
                Label("Watch how", systemImage: "play.circle.fill").labelStyle(TightLabel())
                    .rdText(.captionStrong)
                    .padding(.horizontal, 12).frame(minHeight: 36)
                    .background(Theme.primary.opacity(0.1), in: Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.primary)
            .accessibilityLabel("Watch a video of how to do this")
            .accessibilityIdentifier("watchHow")
            .fullScreenCover(isPresented: $playing) { VideoSheet(url: url) }
        }
    }

    private struct VideoSheet: View {
        let url: URL
        @Environment(\.dismiss) private var dismiss
        @State private var player: AVPlayer?

        var body: some View {
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                if let player { VideoPlayer(player: player).ignoresSafeArea(edges: .bottom) }
                Button { dismiss() } label: {
                    Label("Close", systemImage: "xmark").labelStyle(TightLabel())
                        .rdText(.captionStrong).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(minHeight: 40)
                        .background(.white.opacity(0.2), in: Capsule())
                }
                .padding(16)
                .accessibilityIdentifier("closeVideo")
            }
            .onAppear {
                Speaker.shared.stop()
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
                let p = AVPlayer(url: url)
                player = p
                p.play()
            }
            .onDisappear { player?.pause() }
        }
    }
}
