// SPDX-License-Identifier: Apache-2.0
import Foundation
import PackagePlugin

/// Bind the reported identity to the selected SwiftPM graph and its checkout.
/// SwiftPM can omit the revision when loading the resolved package manifest.
/// Only that documented absence is permitted; a supplied revision must agree.
@main
struct SwiftMDVersionPlugin: BuildToolPlugin {
    enum Failure: Error, CustomStringConvertible {
        case producer(String)
        var description: String {
            switch self { case .producer(let reason):
                "SwiftMD CLI requires one version-resolved Swift-GFM Git dependency: \(reason)"
            }
        }
    }

    static func validRevision(_ value: String) -> Bool {
        value.utf8.count == 40 && value.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
    }

    static func detachedHead(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 43) ?? Data()
        guard var value = String(data: data, encoding: .utf8) else {
            throw Failure.producer("checkout HEAD is not UTF-8")
        }
        if value.hasSuffix("\n") { value.removeLast() }
        if value.hasSuffix("\r") { value.removeLast() }
        guard validRevision(value) else {
            throw Failure.producer("checkout HEAD is not a detached full commit")
        }
        return value
    }

    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        let producers = context.package.dependencies.map(\.package).filter { $0.id.lowercased() == "swift-gfm" }
        guard producers.count == 1, let package = producers.first else {
            throw Failure.producer("missing or duplicate package identity")
        }
        guard case let .repository(url, version, graphRevision) = package.origin else {
            throw Failure.producer("expected repository origin, not a local override")
        }
        let normalized = url.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard normalized == "https://github.com/thorfuchs/swift-gfm.git" ||
              normalized == "https://github.com/thorfuchs/swift-gfm" else {
            throw Failure.producer("unexpected repository origin")
        }
        guard version.range(of: #"^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$"#,
                            options: .regularExpression) != nil else {
            throw Failure.producer("expected stable semantic version")
        }
        // SwiftPM's Workspace.loadManifest supplies a version but revision:nil;
        // PluginContextSerializer represents that as the literal "no revision".
        // Read only the graph-selected working copy's detached Git HEAD, never
        // a search path, an environment variable or an arbitrary lockfile.
        let head = package.directoryURL.appendingPathComponent(".git/HEAD")
        let revision = try Self.detachedHead(head)
        guard graphRevision == "no revision" || graphRevision == revision else {
            throw Failure.producer("graph revision disagrees with checkout HEAD")
        }
        let output = context.pluginWorkDirectoryURL
            .appendingPathComponent("ResolvedSwiftGFM-\(version)-\(revision).swift")
        let writer = try context.tool(named: "SwiftMDVersionWriter")
        return [.buildCommand(displayName: "Embed resolved Swift-GFM release identity",
                              executable: writer.url,
                              arguments: [version, revision, head.path, output.path],
                              inputFiles: [head], outputFiles: [output])]
    }
}
