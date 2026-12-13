import Foundation
import revival

do {
    try await runCommand(Array(CommandLine.arguments.dropFirst()))
} catch {
    printError("\(error)")
    exit(1)
}
