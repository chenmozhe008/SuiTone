import Foundation
import Testing
@testable import PhotoEdit

@Suite struct EnginePathsTests {
    @Test func packagedEngineUsesWritableUserDirectoryAndDevelopmentRootStillWorks() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let resources = base.appendingPathComponent("Resources")
        let home = base.appendingPathComponent("home")
        let project = base.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: resources.appendingPathComponent("engine"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try Data().write(to: resources.appendingPathComponent("engine/service.py"))

        let bundled = EnginePaths.resolve(explicitRoot: nil, resourceRoot: resources, projectRoot: project.path, home: home)
        #expect(bundled.script == resources.appendingPathComponent("engine/service.py"))
        #expect(bundled.python == resources.appendingPathComponent("python/bin/python3"))
        #expect(bundled.root == home.appendingPathComponent("Library/Application Support/SuiTone", isDirectory: true))

        let explicit = EnginePaths.resolve(explicitRoot: project, resourceRoot: resources, projectRoot: nil, home: home)
        #expect(explicit.root == project)
        #expect(explicit.script == project.appendingPathComponent("engine/service.py"))
        #expect(explicit.python == home.appendingPathComponent("Library/Application Support/SuiTone/runtime/venv/bin/python"))

        // 旧路径 ~/.cache/photo-edit/venv 仍存在且新路径不存在时自动兼容回退
        let legacyPython = home.appendingPathComponent(".cache/photo-edit/venv/bin/python")
        try FileManager.default.createDirectory(at: legacyPython.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: legacyPython)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: legacyPython.path)
        let legacyFallback = EnginePaths.resolve(explicitRoot: project, resourceRoot: resources, projectRoot: nil, home: home)
        #expect(legacyFallback.python == legacyPython)

        let development = EnginePaths.resolve(explicitRoot: nil, resourceRoot: nil, projectRoot: project.path, home: home)
        #expect(development.root == project)
        let bin = resources.appendingPathComponent("engine-bin/suitone-engine")
        try FileManager.default.createDirectory(at: bin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: bin)
        let frozen = EnginePaths.resolve(explicitRoot: nil, resourceRoot: resources, projectRoot: project.path, home: home)
        #expect(frozen.bundledExecutable && frozen.python == bin)
        #expect(frozen.root == home.appendingPathComponent("Library/Application Support/SuiTone", isDirectory: true))
    }
}
