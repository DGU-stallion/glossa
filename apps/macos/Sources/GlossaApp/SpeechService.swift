import AVFoundation
import Foundation

public enum SpeechEngineMode: String, CaseIterable, Identifiable, Sendable {
    case system = "系统离线"
    case googleGemini = "Google TTS"
    public var id: String { rawValue }
}

public enum SpeechAccent: String, CaseIterable, Identifiable, Sendable {
    case us = "en-US"
    case gb = "en-GB"
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .us: return "美音"
        case .gb: return "英音"
        }
    }
}

@MainActor
public final class SpeechService: NSObject, ObservableObject {
    public static let defaultGoogleModel = "gemini-2.5-flash-preview-tts"
    private static let remoteTimeoutSeconds: TimeInterval = 12
    private static let cacheCapacity = 24
    private static let defaultSampleRate = 24_000
    private static let fallbackNotice = "Google TTS 不可用，已切回系统离线"
    private static let missingKeyNotice = "未配置 Google API Key，已使用系统离线朗读"

    @Published public private(set) var activeText: String?
    @Published public private(set) var isSpeaking: Bool = false
    @Published public private(set) var isLoadingRemote: Bool = false
    @Published public private(set) var lastNotice: String?

    private let synthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var remoteTask: Task<Void, Never>?
    private var cache = WAVLRUCache(capacity: cacheCapacity)
    private var requestID: UInt64 = 0
    private var activeUtteranceID: ObjectIdentifier?
    private var activePlayerID: ObjectIdentifier?

    public override init() {
        super.init()
        synthesizer.delegate = self
    }

    public func toggleSpeak(
        _ text: String,
        mode: SpeechEngineMode,
        accent: SpeechAccent,
        googleAPIKey: String,
        googleModel: String = defaultGoogleModel
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if activeText == trimmed && (isSpeaking || isLoadingRemote) {
            stop()
            return
        }

        stop()
        activeText = trimmed
        let currentRequestID = requestID

        let trimmedKey = googleAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard mode == .googleGemini else {
            speakWithSystem(trimmed, accent: accent)
            return
        }
        guard !trimmedKey.isEmpty else {
            lastNotice = Self.missingKeyNotice
            speakWithSystem(trimmed, accent: accent)
            return
        }

        let trimmedModel = googleModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = trimmedModel.isEmpty ? Self.defaultGoogleModel : trimmedModel
        let cacheKey = "\(trimmed)|\(accent.rawValue)|\(model)"

        if let cachedWAV = cache.get(cacheKey) {
            if playWAVData(cachedWAV) {
                return
            }
            cache.remove(cacheKey)
        }

        isLoadingRemote = true
        remoteTask = Task { [weak self] in
            let wavData = await Self.fetchGoogleTTSWAV(
                text: trimmed,
                accent: accent,
                apiKey: trimmedKey,
                model: model
            )
            guard !Task.isCancelled, let self, self.requestID == currentRequestID else {
                return
            }
            self.remoteTask = nil
            self.isLoadingRemote = false

            if let wavData, self.playWAVData(wavData) {
                self.cache.set(cacheKey, data: wavData)
                return
            }

            self.lastNotice = Self.fallbackNotice
            self.speakWithSystem(trimmed, accent: accent)
        }
    }

    public func stop() {
        requestID &+= 1
        remoteTask?.cancel()
        remoteTask = nil
        activeUtteranceID = nil
        activePlayerID = nil

        synthesizer.stopSpeaking(at: .immediate)
        audioPlayer?.delegate = nil
        audioPlayer?.stop()
        audioPlayer = nil

        isSpeaking = false
        isLoadingRemote = false
        activeText = nil
        lastNotice = nil
    }

    public static func bestSystemVoice(for accent: SpeechAccent) -> AVSpeechSynthesisVoice? {
        let preferred = preferredVoiceNames(for: accent)
        let exactMatches = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == accent.rawValue }
            .sorted { lhs, rhs in
                if lhs.quality.rawValue != rhs.quality.rawValue {
                    return lhs.quality.rawValue > rhs.quality.rawValue
                }
                let lhsRank = preferredVoiceRank(for: lhs.name, in: preferred)
                let rhsRank = preferredVoiceRank(for: rhs.name, in: preferred)
                if lhsRank != rhsRank {
                    return lhsRank < rhsRank
                }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        return exactMatches.first ?? AVSpeechSynthesisVoice(language: accent.rawValue)
    }

    private static func preferredVoiceNames(for accent: SpeechAccent) -> [String] {
        switch accent {
        case .us: return ["Samantha", "Ava", "Allison", "Nicky", "Aaron"]
        case .gb: return ["Daniel", "Serena", "Kate", "Oliver", "Martha"]
        }
    }

    private static func preferredVoiceRank(for name: String, in preferred: [String]) -> Int {
        preferred.firstIndex { candidate in
            name == candidate || name.hasPrefix("\(candidate) (")
        } ?? preferred.count
    }

    public static func extractSampleRate(from mimeType: String?) -> Int {
        guard let mimeType,
              let regex = try? NSRegularExpression(pattern: #"rate=(\d+)"#, options: .caseInsensitive),
              let match = regex.firstMatch(in: mimeType, range: NSRange(mimeType.startIndex..., in: mimeType)),
              let range = Range(match.range(at: 1), in: mimeType),
              let parsed = Int(mimeType[range]),
              parsed > 0 else {
            return defaultSampleRate
        }
        return parsed
    }

    // Gemini TTS 返回裸 PCM，AVAudioPlayer 需补齐标准 44 字节 RIFF/WAVE 头才能播放。
    public static func wrapPCMInWAV(
        pcmData: Data,
        sampleRate: Int,
        channels: Int = 1,
        bitsPerSample: Int = 16
    ) -> Data {
        let safeSampleRate = max(1, sampleRate)
        let safeChannels = max(1, channels)
        let safeBitsPerSample = max(8, bitsPerSample)
        let blockAlign = safeChannels * (safeBitsPerSample / 8)
        let byteRate = safeSampleRate * blockAlign
        let dataSize = UInt32(clamping: pcmData.count)
        let chunkSize = UInt32(clamping: 36 + pcmData.count)

        var header = Data(capacity: 44)
        header.append(contentsOf: Array("RIFF".utf8))
        appendLittleEndian(chunkSize, to: &header)
        header.append(contentsOf: Array("WAVE".utf8))
        header.append(contentsOf: Array("fmt ".utf8))
        appendLittleEndian(UInt32(16), to: &header)
        appendLittleEndian(UInt16(1), to: &header)
        appendLittleEndian(UInt16(clamping: safeChannels), to: &header)
        appendLittleEndian(UInt32(clamping: safeSampleRate), to: &header)
        appendLittleEndian(UInt32(clamping: byteRate), to: &header)
        appendLittleEndian(UInt16(clamping: blockAlign), to: &header)
        appendLittleEndian(UInt16(clamping: safeBitsPerSample), to: &header)
        header.append(contentsOf: Array("data".utf8))
        appendLittleEndian(dataSize, to: &header)
        header.append(pcmData)
        return header
    }

    private func speakWithSystem(_ text: String, accent: SpeechAccent) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.bestSystemVoice(for: accent)
        activeUtteranceID = ObjectIdentifier(utterance)
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    private func playWAVData(_ data: Data) -> Bool {
        do {
            let player = try AVAudioPlayer(data: data)
            player.delegate = self
            guard player.prepareToPlay(), player.play() else {
                player.delegate = nil
                return false
            }
            audioPlayer = player
            activePlayerID = ObjectIdentifier(player)
            isSpeaking = true
            return true
        } catch {
            return false
        }
    }

    private func clearPlaybackState() {
        activeUtteranceID = nil
        activePlayerID = nil
        audioPlayer?.delegate = nil
        audioPlayer = nil
        isSpeaking = false
        isLoadingRemote = false
        activeText = nil
    }

    private static func appendLittleEndian<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
    }

    private static func buildEndpointURL(model: String) -> URL? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._")
        guard let encodedModel = model.addingPercentEncoding(withAllowedCharacters: allowed) else {
            return nil
        }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "generativelanguage.googleapis.com"
        components.percentEncodedPath = "/v1beta/models/\(encodedModel):generateContent"
        return components.url
    }

    private static func hasRIFFWAVEHeader(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        return data.prefix(4).elementsEqual("RIFF".utf8)
            && data.dropFirst(8).prefix(4).elementsEqual("WAVE".utf8)
    }

    private static func fetchGoogleTTSWAV(
        text: String,
        accent: SpeechAccent,
        apiKey: String,
        model: String
    ) async -> Data? {
        guard let url = buildEndpointURL(model: model) else {
            return nil
        }

        let accentPhrase = accent == .us ? "an American accent" : "a British accent"
        let voiceName = accent == .us ? "Zephyr" : "Puck"
        let prompt = "Read the following English text naturally with \(accentPhrase). Only speak the text itself:\n\(text)"

        let payload = GeminiTTSRequest(
            contents: [.init(parts: [.init(text: prompt)])],
            generationConfig: .init(
                responseModalities: ["AUDIO"],
                speechConfig: .init(
                    voiceConfig: .init(
                        prebuiltVoiceConfig: .init(voiceName: voiceName)
                    )
                )
            )
        )

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = remoteTimeoutSeconds
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")

        guard let body = try? JSONEncoder().encode(payload) else {
            return nil
        }
        request.httpBody = body

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard !Task.isCancelled,
                  let httpResponse = response as? HTTPURLResponse,
                  (200..<300).contains(httpResponse.statusCode) else {
                return nil
            }
            let decoded = try JSONDecoder().decode(GeminiTTSResponse.self, from: data)
            guard let inlineData = decoded.candidates?.first?.content?.parts?.compactMap(\.inlineData).first,
                  let base64 = inlineData.data,
                  let rawAudio = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
                  !rawAudio.isEmpty else {
                return nil
            }
            if hasRIFFWAVEHeader(rawAudio) {
                return rawAudio
            }
            let sampleRate = extractSampleRate(from: inlineData.mimeType)
            return wrapPCMInWAV(pcmData: rawAudio, sampleRate: sampleRate)
        } catch {
            return nil
        }
    }
}

extension SpeechService: AVSpeechSynthesizerDelegate {
    nonisolated public func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didFinish utterance: AVSpeechUtterance
    ) {
        let utteranceID = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, self.activeUtteranceID == utteranceID else { return }
            self.clearPlaybackState()
        }
    }

    nonisolated public func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didCancel utterance: AVSpeechUtterance
    ) {
        let utteranceID = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, self.activeUtteranceID == utteranceID else { return }
            self.clearPlaybackState()
        }
    }
}

extension SpeechService: AVAudioPlayerDelegate {
    nonisolated public func audioPlayerDidFinishPlaying(
        _ player: AVAudioPlayer,
        successfully flag: Bool
    ) {
        let playerID = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, self.activePlayerID == playerID else { return }
            self.clearPlaybackState()
        }
    }

    nonisolated public func audioPlayerDecodeErrorDidOccur(
        _ player: AVAudioPlayer,
        error: (any Error)?
    ) {
        let playerID = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self, self.activePlayerID == playerID else { return }
            self.clearPlaybackState()
        }
    }
}

private struct WAVLRUCache {
    private let capacity: Int
    private var entries: [String: Data] = [:]
    private var order: [String] = []

    init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    mutating func get(_ key: String) -> Data? {
        guard let value = entries[key] else { return nil }
        moveToEnd(key)
        return value
    }

    mutating func set(_ key: String, data: Data) {
        entries[key] = data
        moveToEnd(key)
        while order.count > capacity {
            let evicted = order.removeFirst()
            entries.removeValue(forKey: evicted)
        }
    }

    mutating func remove(_ key: String) {
        entries.removeValue(forKey: key)
        order.removeAll { $0 == key }
    }

    private mutating func moveToEnd(_ key: String) {
        order.removeAll { $0 == key }
        order.append(key)
    }
}

private struct GeminiTTSRequest: Encodable {
    struct Content: Encodable {
        struct Part: Encodable {
            let text: String
        }
        let parts: [Part]
    }

    struct GenerationConfig: Encodable {
        struct SpeechConfig: Encodable {
            struct VoiceConfig: Encodable {
                struct PrebuiltVoiceConfig: Encodable {
                    let voiceName: String
                }
                let prebuiltVoiceConfig: PrebuiltVoiceConfig
            }
            let voiceConfig: VoiceConfig
        }
        let responseModalities: [String]
        let speechConfig: SpeechConfig
    }

    let contents: [Content]
    let generationConfig: GenerationConfig
}

private struct GeminiTTSResponse: Decodable {
    struct Candidate: Decodable {
        struct Content: Decodable {
            struct Part: Decodable {
                struct InlineData: Decodable {
                    let mimeType: String?
                    let data: String?
                }
                let inlineData: InlineData?
            }
            let parts: [Part]?
        }
        let content: Content?
    }
    let candidates: [Candidate]?
}
