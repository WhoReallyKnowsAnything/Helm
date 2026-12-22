import Foundation
import Testing
@testable import Helm

/// The project cost cap read from `project_cap` (D-20): a number, or nil when the row or the table is absent.
@Suite(.serialized) struct ProjectCapReadTests {
    private static let table = "CREATE TABLE project_cap (id INTEGER PRIMARY KEY CHECK(id = 1), cap_usd REAL NOT NULL, updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP);"

    private func state(of fx: FixtureProject) throws -> WorkerState {
        let reader = WorkerDatabase(project: fx.path)
        defer { reader.close() }
        guard case .loaded(let state) = reader.read() else { throw NSError(domain: "ProjectCapReadTests", code: 1) }
        return state
    }

    @Test func aRowInTheTableReadsAsTheCap() throws {
        let fx = try FixtureProject.make()
        defer { fx.remove() }
        try fx.sql(Self.table + "INSERT INTO project_cap (id, cap_usd) VALUES (1, 20.5);")
        #expect(try state(of: fx).projectCapUsd == 20.5)
    }

    @Test func noRowAndNoTableBothReadNilAndLeaveMissingAsItWas() throws {
        let withoutTable = try FixtureProject.make()
        let withoutRow = try FixtureProject.make()
        defer { withoutTable.remove(); withoutRow.remove() }
        try withoutRow.sql(Self.table)
        let plain = try state(of: withoutTable)
        let empty = try state(of: withoutRow)
        #expect(plain.projectCapUsd == nil)
        #expect(empty.projectCapUsd == nil)
        #expect(plain.missing.isEmpty && empty.missing.isEmpty)
        #expect(plain.rows.count == empty.rows.count && !plain.rows.isEmpty)
    }

    @Test func readingTheCapLeavesTheDatabaseFileUnchanged() throws {
        let fx = try FixtureProject.make()
        defer { fx.remove() }
        try fx.sql(Self.table + "INSERT INTO project_cap (id, cap_usd) VALUES (1, 3);")
        let before = WorkerFiles.bytes(fx.dbPath)
        _ = try state(of: fx)
        #expect(WorkerFiles.bytes(fx.dbPath) == before)
    }
}
