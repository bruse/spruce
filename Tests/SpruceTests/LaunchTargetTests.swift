import Foundation
import Testing
@testable import Spruce

@Suite
struct LaunchTargetTests {
    @Test
    func defaultsToHomeDirectoryWithoutArguments() {
        let url = LaunchTarget.resolve(
            arguments: ["Spruce"],
            workingDirectory: "/tmp",
            homeDirectory: "/Users/tester"
        )

        #expect(url.path == "/Users/tester")
    }

    @Test
    func usesAbsoluteArgumentWhenProvided() {
        let url = LaunchTarget.resolve(
            arguments: ["Spruce", "/var/log"],
            workingDirectory: "/tmp",
            homeDirectory: "/Users/tester"
        )

        #expect(url.path == "/var/log")
    }

    @Test
    func resolvesRelativeArgumentAgainstWorkingDirectory() {
        let url = LaunchTarget.resolve(
            arguments: ["Spruce", "Documents"],
            workingDirectory: "/Users/tester",
            homeDirectory: "/Users/tester"
        )

        #expect(url.path == "/Users/tester/Documents")
    }
}
