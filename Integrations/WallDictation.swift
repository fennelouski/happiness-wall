import Foundation
import Observation

#if canImport(Speech) && canImport(AVFoundation) && (os(iOS) || os(macOS) || os(visionOS))
import Speech
import AVFoundation

@MainActor @Observable final class WallDictation {
    private(set) var transcript = ""
    private(set) var isRecording = false
    private(set) var isFinishing = false
    private(set) var error: WallIntegrationError?

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var tapInstalled = false
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var deadline: Task<Void, Never>?
    @ObservationIgnored private var audioSessionActive = false

    /// A draft-only stream. Never writes audio to disk and never falls back to network recognition.
    func start(locale: Locale = .current) async throws {
        cancel()
        let token = generation
        guard let recognizer = SFSpeechRecognizer(locale: locale),
              recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            throw WallIntegrationError.unavailable
        }
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard generation == token, !Task.isCancelled else { throw CancellationError() }
        guard status == .authorized else { throw WallIntegrationError.permissionDenied }
        #if os(macOS)
        let microphone = await AVCaptureDevice.requestAccess(for: .audio)
        #else
        let microphone = await AVAudioApplication.requestRecordPermission()
        #endif
        guard generation == token, !Task.isCancelled else { throw CancellationError() }
        guard microphone else { throw WallIntegrationError.permissionDenied }

        do {
            #if !os(macOS)
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.record, mode: .measurement)
            try audioSession.setActive(true)
            audioSessionActive = true
            #endif
            let noteRequest = SFSpeechAudioBufferRecognitionRequest()
            noteRequest.requiresOnDeviceRecognition = true
            noteRequest.shouldReportPartialResults = true
            noteRequest.taskHint = .dictation
            request = noteRequest
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate > 0 else { throw WallIntegrationError.noMicrophone }
            input.installTap(onBus: 0, bufferSize: 1_024, format: format) { buffer, _ in
                noteRequest.append(buffer)
            }
            tapInstalled = true
            engine.prepare()
            try engine.start()
            isRecording = true
            task = recognizer.recognitionTask(with: noteRequest) { [weak self] result, failure in
                let text = result?.bestTranscription.formattedString
                let finished = result?.isFinal == true
                let failed = failure != nil
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token else { return }
                    if let text { self.transcript = text }
                    if finished || failed {
                        if failed && !finished && !self.isFinishing { self.error = .unavailable }
                        self.finish()
                    }
                }
            }
            deadline = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                self?.stop()
            }
        } catch {
            cancel()
            throw error
        }
    }

    /// Release capture immediately, then give Speech a moment to finalize the draft.
    func stop() {
        guard isRecording else { return }
        stopInput()
        isRecording = false
        isFinishing = true
        request?.endAudio()
        deadline?.cancel()
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            self?.finish()
        }
    }

    /// Call when the composer disappears or the app becomes inactive.
    func cancel() {
        finish()
        transcript = ""
        error = nil
    }

    private func stopInput() {
        engine.stop()
        if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
        #if !os(macOS)
        if audioSessionActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            audioSessionActive = false
        }
        #endif
    }

    private func finish() {
        generation = UUID()
        deadline?.cancel()
        deadline = nil
        stopInput()
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        isRecording = false
        isFinishing = false
    }
}
#else
@MainActor @Observable final class WallDictation {
    private(set) var transcript = ""
    private(set) var isRecording = false
    private(set) var isFinishing = false
    private(set) var error: WallIntegrationError?
    func start(locale: Locale = .current) async throws { throw WallIntegrationError.unavailable }
    func stop() {}
    func cancel() {}
}
#endif
