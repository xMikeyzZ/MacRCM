import Foundation
import MTPKit
import SwitchKit
import TerminalUI

setvbuf(stdout, nil, _IOLBF, 0)

func main(_ input: [String]) throws {
    let args = Args(Array(input.dropFirst()))
    switch input.first {
    case "status": try runStatus(args)
    case "payload": try runPayload(args)
    case "theme": try runTheme(args)
    case "hekate": try runHekate(args)
    case "send": try runSend(args)
    case nil where isatty(0) == 1 && isatty(1) == 1: do { try Menus().run() } catch is Quit {}
    case nil, "help", "-h", "--help": print(help)
    default: throw AppError.usage("There is no command '\(input[0])'. See macrcm help.")
    }
}

func message(_ e: Error) -> String {
    (e as? AppError)?.description ?? (e as? MTPError)?.description ?? e.localizedDescription
}

do { try main(Array(CommandLine.arguments.dropFirst())) } catch {
    FileHandle.standardError.write(Data("\(message(error))\n".utf8))
    exit((error as? AppError)?.exitCode ?? 1)
}
