import Foundation

do {
    try runCommand(Array(CommandLine.arguments.dropFirst()))
} catch {
    printError("\(error)")
    exit(1)
}
