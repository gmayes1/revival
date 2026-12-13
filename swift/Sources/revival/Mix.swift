import AVFoundation
import Foundation

struct EQBand: Codable {
    let type: String
    let f: Float
    let g: Float?
    let bw: Float?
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

func makeEQ(_ bands: [EQBand]) -> AVAudioUnitEQ {
    let eq = AVAudioUnitEQ(numberOfBands: max(1, bands.count))
    for (i, b) in bands.enumerated() {
        let p = eq.bands[i]
        p.frequency = b.f
        p.gain = b.g ?? 0
        p.bandwidth = b.bw ?? 1
        p.bypass = false
        switch b.type {
        case "highpass": p.filterType = .highPass
        case "lowpass": p.filterType = .lowPass
        case "lowshelf": p.filterType = .lowShelf
        case "highshelf": p.filterType = .highShelf
        default: p.filterType = .parametric
        }
    }
    if bands.isEmpty { eq.bands[0].bypass = true }
    return eq
}

func renderMix(specURL: URL) throws {
    let spec = try JSONDecoder().decode(MixSpec.self, from: Data(contentsOf: specURL))
    let base = specURL.deletingLastPathComponent()
    let engine = AVAudioEngine()
    let files = try spec.stems.map { try AVAudioFile(forReading: base.appending(path: $0.file)) }
    let format = files[0].processingFormat
    let frames = files.map(\.length).max()!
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
        let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
        engine.attach(limiter)
        try engine.connectNode(masterEQ, to: limiter, format: format)
        last = limiter
    }
    try engine.connectNode(last, to: engine.mainMixerNode, format: format)
    try engine.start()
    for player in players { try player.playAudio() }
    let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: format.channelCount, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true]
    let out = try AVAudioFile(forWriting: base.appending(path: spec.out), settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: engine.manualRenderingMaximumFrameCount)!
    while engine.manualRenderingSampleTime < frames {
        let n = min(AVAudioFrameCount(frames - engine.manualRenderingSampleTime), buffer.frameCapacity)
        let status = try engine.renderOffline(n, to: buffer)
        guard status == .success else { break }
        try out.write(from: buffer)
    }
    engine.stop()
}
