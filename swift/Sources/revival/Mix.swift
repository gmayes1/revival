import AVFoundation
import Foundation

struct EQBand: Codable {
    enum Kind: String, Codable {
        case parametric, highpass, lowpass, lowshelf, highshelf

        var filterType: AVAudioUnitEQFilterType {
            switch self {
            case .parametric: .parametric
            case .highpass: .highPass
            case .lowpass: .lowPass
            case .lowshelf: .lowShelf
            case .highshelf: .highShelf
            }
        }
    }

    let kind: Kind
    let frequency: Float
    let gain: Float?
    let bandwidth: Float?

    enum CodingKeys: String, CodingKey {
        case kind = "type"
        case frequency = "f"
        case gain = "g"
        case bandwidth = "bw"
    }
}

struct StemSpec: Codable {
    let file: String
    let gain: Float
    let eq: [EQBand]?
}

struct MixSpec: Codable {
    let stems: [StemSpec]
    let master: [EQBand]
    let limiter: Bool
    let out: String
}

enum MixError: Error, CustomStringConvertible {
    case noStems
    case renderFailed(AVAudioEngineManualRenderingStatus)

    var description: String {
        switch self {
        case .noStems: "the mix spec lists no stems"
        case .renderFailed(let status): "offline render stopped with status \(status.rawValue)"
        }
    }
}

func makeEQ(_ bands: [EQBand]) -> AVAudioUnitEQ {
    let eq = AVAudioUnitEQ(numberOfBands: max(1, bands.count))
    for (parameters, band) in zip(eq.bands, bands) {
        parameters.filterType = band.kind.filterType
        parameters.frequency = band.frequency
        parameters.gain = band.gain ?? 0
        parameters.bandwidth = band.bandwidth ?? 1
        parameters.bypass = false
    }
    if bands.isEmpty { eq.bands[0].bypass = true }
    return eq
}

func makePeakLimiter() -> AVAudioUnitEffect {
    AVAudioUnitEffect(
        audioComponentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Effect,
            componentSubType: kAudioUnitSubType_PeakLimiter,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0))
}

func renderMix(specURL: URL) throws {
    let spec = try JSONDecoder().decode(MixSpec.self, from: Data(contentsOf: specURL))
    let base = specURL.deletingLastPathComponent()
    let files = try spec.stems.map { try AVAudioFile(forReading: base.appending(path: $0.file)) }
    guard let format = files.first?.processingFormat, let frames = files.map(\.length).max() else {
        throw MixError.noStems
    }
    for (stem, file) in zip(spec.stems, files) where file.processingFormat.sampleRate != format.sampleRate {
        throw AudioError.formatMismatch(
            stem.file, expected: "\(format.sampleRate) Hz", found: "\(file.processingFormat.sampleRate) Hz")
    }

    let engine = AVAudioEngine()
    try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
    let bus = AVAudioMixerNode()
    engine.attach(bus)
    var players: [AVAudioPlayerNode] = []
    for (stem, file) in zip(spec.stems, files) {
        let player = AVAudioPlayerNode()
        let eq = makeEQ(stem.eq ?? [])
        engine.attach(player)
        engine.attach(eq)
        try engine.connectNode(player, to: eq, format: file.processingFormat)
        try engine.connectNode(eq, to: bus, format: format)
        player.volume = pow(10, stem.gain / 20)
        player.scheduleFile(file, at: nil)
        players.append(player)
    }
    let masterEQ = makeEQ(spec.master)
    engine.attach(masterEQ)
    try engine.connectNode(bus, to: masterEQ, format: format)
    var last: AVAudioNode = masterEQ
    if spec.limiter {
        let limiter = makePeakLimiter()
        engine.attach(limiter)
        try engine.connectNode(masterEQ, to: limiter, format: format)
        last = limiter
    }
    try engine.connectNode(last, to: engine.mainMixerNode, format: format)
    try engine.start()
    defer { engine.stop() }
    for player in players { try player.playAudio() }

    let out = try createAudioFile(
        base.appending(path: spec.out), rate: format.sampleRate, channels: Int(format.channelCount))
    let buffer = try makeBuffer(engine.manualRenderingFormat, frames: engine.manualRenderingMaximumFrameCount)
    while engine.manualRenderingSampleTime < frames {
        let count = min(AVAudioFrameCount(frames - engine.manualRenderingSampleTime), buffer.frameCapacity)
        let status = try engine.renderOffline(count, to: buffer)
        guard status == .success else { throw MixError.renderFailed(status) }
        try out.write(from: buffer)
    }
}

func runMix(args: [String]) throws {
    guard let path = args.first else { throw CommandError.usage("revival mix <spec.json>") }
    try renderMix(specURL: URL(fileURLWithPath: path))
}
