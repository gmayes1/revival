import Foundation

enum CommandError: Error, CustomStringConvertible {
    case usage(String)
    case badNumber(String)
    case unknownCommand(String)
    case badTrackRow(String)

    var description: String {
        switch self {
        case .usage(let text): "usage: \(text)"
        case .badNumber(let text): "not a number: \(text)"
        case .unknownCommand(let name): "unknown command: \(name)"
        case .badTrackRow(let row): "bad track row: \(row)"
        }
    }
}

func number(_ text: String) throws(CommandError) -> Double {
    guard let value = Double(text) else { throw .badNumber(text) }
    return value
}

func number(_ args: [String], _ index: Int, default fallback: Double) throws(CommandError) -> Double {
    index < args.count ? try number(args[index]) : fallback
}

package func printError(_ text: String) {
    FileHandle.standardError.write(Data((text + "\n").utf8))
}

let commandSummary = """
    revival tuning <file> [segmentSeconds]
    revival speed <in> <out.wav> <cents>
    revival matrix <outDir> <ref> <refStart> <seconds> <source>...
    revival align <ref> <refStart> <seconds> <src> <aligned.wav> <coverage.wav> [track.csv]
    revival splice <lee.wav> <cooper.wav> <coverage.wav> <out.wav> [gain.csv]
    revival matchhighs <lee.wav> <target.wav> <out.wav>
    revival mix <spec.json>
    revival bass <in> <out.wav> [liftDB] [humpAllowanceDB] [humpMaxCutDB]
    revival bassline <in> <bass.wav> <rest.wav> [track.csv] [use-track.csv]
    revival highs <in> <out.wav> [amountDB] [extraTiltDBPerOctave] [crossoverHz]
    revival master <in> <out.flac|out.wav> [targetLUFS] [truePeakDBTP]
    revival rhythm <audio>
    revival syncreport <audio.wav> <out.csv> [seconds]
    revival onsets <audio> <out.csv> [--drums drums.wav --offset s] [--mode mix|drums|show] [--gap s] [--gate f]
    revival key <audio> <harmonicStem> <stemOffsetSeconds> [bassTrack.csv bassOffsetSeconds]
    revival visualize <stemsDir> <startSeconds> <seconds> <out.mp4|out.png> <audio.wav> [stillSeconds]
    """

package func runCommand(_ args: [String]) async throws {
    guard let name = args.first else { throw CommandError.usage(commandSummary) }
    let rest = Array(args.dropFirst())
    switch name {
    case "tuning": try runTuning(args: rest)
    case "speed": try runSpeed(args: rest)
    case "matrix": try runMatrix(args: rest)
    case "align": try runAlign(args: rest)
    case "splice": try runSplice(args: rest)
    case "matchhighs": try runMatchHighs(args: rest)
    case "mix": try runMix(args: rest)
    case "bass": try runBass(args: rest)
    case "bassline": try runBassLine(args: rest)
    case "highs": try runHighs(args: rest)
    case "master": try await runMaster(args: rest)
    case "visualize": try await runVisualize(args: rest)
    case "rhythm": try await runRhythm(args: rest)
    case "syncreport": try await runSyncReport(args: rest)
    case "onsets": try runOnsets(args: rest)
    case "key": try await runKey(args: rest)
    default: throw CommandError.unknownCommand(name)
    }
}
