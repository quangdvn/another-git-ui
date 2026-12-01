import GHAuth
import Testing
@testable import AppState

@MainActor
@Suite struct SetupCheckStoreTests {
    @Test func aSupersededCheckDoesNotOverwriteTheLatest() async {
        let (entered, enteredContinuation) = AsyncStream<Void>.makeStream()
        let (release, releaseContinuation) = AsyncStream<Void>.makeStream()
        let store = SetupCheckStore { override in
            guard override == "slow" else {
                return SetupReport(version: "latest")
            }
            enteredContinuation.yield()
            for await _ in release {}
            return SetupReport(problem: .ghNotFound)
        }

        let slow = Task { await store.refresh(ghPathOverride: "slow") }
        for await _ in entered { break }
        await store.refresh(ghPathOverride: "fast")
        releaseContinuation.finish()
        await slow.value

        #expect(store.report == SetupReport(version: "latest"))
        #expect(!store.isChecking)
    }

    @Test func aCancelledCheckKeepsThePreviousReport() async {
        let (release, releaseContinuation) = AsyncStream<Void>.makeStream()
        let store = SetupCheckStore { _ in
            for await _ in release {}
            return SetupReport(problem: .commandFailed("cancelled"))
        }

        let task = Task { await store.refresh(ghPathOverride: nil) }
        task.cancel()
        releaseContinuation.finish()
        await task.value

        #expect(store.report == nil)
        #expect(!store.isChecking)
    }
}
