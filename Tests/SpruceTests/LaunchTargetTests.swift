import XCTest
@testable import Spruce

final class LaunchTargetTests: XCTestCase {
    func testDefaultsToHomeDirectoryWithoutArguments() {
        let url = LaunchTarget.resolve(
            arguments: ["Spruce"],
            workingDirectory: "/tmp",
            homeDirectory: "/Users/tester"
        )

        XCTAssertEqual(url.path, "/Users/tester")
    }

    func testUsesAbsoluteArgumentWhenProvided() {
        let url = LaunchTarget.resolve(
            arguments: ["Spruce", "/var/log"],
            workingDirectory: "/tmp",
            homeDirectory: "/Users/tester"
        )

        XCTAssertEqual(url.path, "/var/log")
    }

    func testResolvesRelativeArgumentAgainstWorkingDirectory() {
        let url = LaunchTarget.resolve(
            arguments: ["Spruce", "Documents"],
            workingDirectory: "/Users/tester",
            homeDirectory: "/Users/tester"
        )

        XCTAssertEqual(url.path, "/Users/tester/Documents")
    }
}

