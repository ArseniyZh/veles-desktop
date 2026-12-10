import AppKit
import Foundation

let applicationStateTimeoutSeconds = 10.0
let statePollIntervalSeconds = 0.05

guard CommandLine.arguments.count == 2,
  let processID = Int32(CommandLine.arguments[1]), processID > 0
else {
  fputs("Usage: quit-application PID (positive integer)\n", stderr)
  exit(2)
}

guard let application = NSRunningApplication(processIdentifier: processID) else { exit(0) }
let deadline = Date().addingTimeInterval(applicationStateTimeoutSeconds)
while !application.isFinishedLaunching && !application.isTerminated && Date() < deadline {
  RunLoop.current.run(until: Date().addingTimeInterval(statePollIntervalSeconds))
}
if !application.isTerminated && !application.terminate() {
  fputs("Application did not accept the quit request\n", stderr)
  exit(1)
}
// Принятый запрос Quit ещё не означает завершение фонового приложения.
let terminationDeadline = Date().addingTimeInterval(applicationStateTimeoutSeconds)
while !application.isTerminated && Date() < terminationDeadline {
  RunLoop.current.run(until: Date().addingTimeInterval(statePollIntervalSeconds))
}
if !application.isTerminated {
  fputs("Application did not terminate after the quit request\n", stderr)
  exit(1)
}
