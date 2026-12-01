import Foundation
import Testing
@testable import Shell

@Suite struct SubprocessRunnerTests {
    let runner = SubprocessRunner()

    @Test func collectsStdoutStderrAndExitCode() async throws {
        let output = try await runner.run(Command("/bin/sh", ["-c", "printf out; printf err >&2; exit 3"]))
        #expect(output.termination == .exited(3))
        #expect(output.stdoutText == "out")
        #expect(output.stderr == "err")
    }

    @Test func drainsMoreThanOneMegabyteOnBothPipes() async throws {
        let output = try await runner.run(Command("/bin/sh", ["-c", "head -c 3000000 /dev/zero; head -c 3000000 /dev/zero >&2"]))
        #expect(output.isSuccess)
        #expect(output.stdout.count == 3_000_000)
        #expect(output.stderr.utf8.count == 64 * 1024)
    }

    @Test func timeoutKillsTheProcess() async {
        let start = ContinuousClock.now
        await #expect(throws: ShellError.timedOut(executable: "/bin/sleep", after: .milliseconds(300))) {
            try await runner.run(Command("/bin/sleep", ["10"], timeout: .milliseconds(300)))
        }
        #expect(ContinuousClock.now - start < .seconds(3))
    }

    @Test func cancellationKillsTheProcess() async throws {
        let start = ContinuousClock.now
        let task = Task { try await runner.run(Command("/bin/sleep", ["10"], timeout: nil)) }
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(3))
    }

    @Test func streamsNulSeparatedRecords() async throws {
        var records: [String] = []
        for try await record in runner.records(Command("/usr/bin/printf", [#"a\0b\0\0c"#]), separator: 0) {
            records.append(String(decoding: record, as: UTF8.self))
        }
        #expect(records == ["a", "b", "", "c"])
    }

    @Test func recordStreamFailsOnNonZeroExit() async {
        let stream = runner.records(Command("/bin/sh", ["-c", "echo boom >&2; exit 2"]), separator: 0x0A)
        await #expect(throws: ShellError.failed(executable: "/bin/sh", termination: .exited(2), stderr: "boom\n")) {
            for try await _ in stream {}
        }
    }
}

@Test(arguments: [
    ("a\nb\n", ["a", "b"]),
    ("a\nb", ["a", "b"]),
    ("a\n\nb\n", ["a", "", "b"]),
    ("", []),
])
func recordSplitterHandlesChunkBoundaries(input: String, expected: [String]) {
    var splitter = RecordSplitter(separator: 0x0A)
    var records: [String] = []
    for byte in Data(input.utf8) {
        records += splitter.append(Data([byte])).map { String(decoding: $0, as: UTF8.self) }
    }
    if let tail = splitter.finish() {
        records.append(String(decoding: tail, as: UTF8.self))
    }
    #expect(records == expected)
}
