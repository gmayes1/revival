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
    revival mix <spec.json>
    revival bass <in> <out.wav> [liftDB] [humpAllowanceDB] [humpMaxCutDB]
    revival bassline <in> <bass.wav> <rest.wav> [track.csv] [use-track.csv]
    revival highs <in> <out.wav> [amountDB] [extraTiltDBPerOctave] [crossoverHz]
    revival master <in> <out.flac|out.wav> [targetLUFS] [truePeakDBTP]
    """

package func runCommand(_ args: [String]) async throws {
    guard let name = args.first else { throw CommandError.usage(commandSummary) }
    let rest = Array(args.dropFirst())
    switch name {
    case "tuning": try runTuning(args: rest)
    case "speed": try runSpeed(args: rest)
    case "matrix": try runMatrix(args: rest)
    case "mix": try runMix(args: rest)
    case "bass": try runBass(args: rest)
    case "bassline": try runBassLine(args: rest)
    case "highs": try runHighs(args: rest)
    case "master": try await runMaster(args: rest)
    default: throw CommandError.unknownCommand(name)
    }
}
