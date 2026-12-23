import Foundation
import Testing
@testable import TokenLens

struct PetLoginTests {
    /// No test touches LaunchAgents, installs a helper or invokes launchctl.
    private final class FakeService {
        var loaded = false
        var failingCommand: String?
        var failNextCheck = false
        var calls = [String]()

        func run(_ arguments: [String]) -> PetLogin.Response {
            let command = arguments.first ?? ""
            calls.append(command)
            if command == failingCommand { return .failed }
            switch command {
            case "print":
                if failNextCheck && calls.count > 1 { return .failed }
                return loaded ? .success : .missing
            case "bootstrap": loaded = true
            case "bootout": loaded = false
            default: return .failed
            }
            return .success
        }
    }

    private func withAgent(_ body: (PetLogin, FakeService) throws -> Void) throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let agent = PetLogin(path: root.appending(path: "test.plist"), program: root.appending(path: "mock").path)
        try body(agent, FakeService())
    }

    @Test func repeatedEnablePreservesWorkingHelperAndDisableRemovesOnlyItsFile() throws {
        try withAgent { agent, service in
            try #require(agent.apply(true, run: service.run))
            let bytes = try Data(contentsOf: agent.path)
            service.calls = []
            #expect(agent.apply(true, run: service.run))
            #expect(service.calls == ["print"])
            #expect(try Data(contentsOf: agent.path) == bytes)
            #expect(agent.apply(false, run: service.run))
            #expect(!service.loaded)
            #expect(!FileManager.default.fileExists(atPath: agent.path.path))
        }
    }

    @Test func failedFirstLaunchOrVerificationLeavesNoNewLoginItem() throws {
        for failCheck in [false, true] {
            try withAgent { agent, service in
                service.failNextCheck = failCheck
                if !failCheck { service.failingCommand = "bootstrap" }
                #expect(!agent.apply(true, run: service.run))
                #expect(!service.loaded)
                #expect(!FileManager.default.fileExists(atPath: agent.path.path))
            }
        }
    }

    @Test func unsuccessfulDisableKeepsOriginalSettingsAndRestoresTheService() throws {
        for failure in ["print", "bootout", "verify"] {
            try withAgent { agent, service in
                try #require(agent.apply(true, run: service.run))
                let bytes = try Data(contentsOf: agent.path)
                service.calls = []
                service.failingCommand = failure
                service.failNextCheck = failure == "verify"
                #expect(!agent.apply(false, run: service.run))
                #expect(service.loaded)
                #expect(try Data(contentsOf: agent.path) == bytes)
            }
        }
    }

    @Test func bootstrapFailureDoesNotRemoveAPreexistingConfiguration() throws {
        try withAgent { agent, service in
            try #require(agent.apply(true, run: service.run))
            let bytes = try Data(contentsOf: agent.path)
            service.loaded = false
            service.failingCommand = "bootstrap"
            #expect(!agent.apply(true, run: service.run))
            #expect(try Data(contentsOf: agent.path) == bytes)
        }
    }

    @Test func anotherBuildAndSymlinksCannotOverwriteTheConfiguredHelper() throws {
        try withAgent { agent, service in
            try #require(agent.apply(true, run: service.run))
            let bytes = try Data(contentsOf: agent.path)
            let other = PetLogin(path: agent.path, program: agent.program + "-copy")
            let linked = PetLogin(path: agent.path.appendingPathExtension("link"), program: agent.program)
            try FileManager.default.createSymbolicLink(at: linked.path, withDestinationURL: agent.path)
            service.calls = []
            for candidate in [other, linked] {
                #expect(!candidate.apply(true, run: service.run))
                #expect(!candidate.apply(false, run: service.run))
            }
            #expect(service.calls.isEmpty)
            #expect(try Data(contentsOf: agent.path) == bytes)
        }
    }
}
