import Foundation
import Testing

@testable import Envelope

extension MailTests {
    /// Comparisons of the two page statements for a mailbox filter.
    @Suite
    struct PageStatementTests {
        /// A random number generator that repeats its sequence for a seed (SplitMix64).
        struct SeededGenerator: RandomNumberGenerator {
            var state: UInt64

            mutating func next() -> UInt64 {
                state &+= 0x9E37_79B9_7F4A_7C15
                var value = state
                value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
                value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
                return value ^ (value >> 31)
            }
        }

        /// Creates a store with random messages, labels, and recipients.
        ///
        /// Messages share received dates, and some have no date, subject, sender, or home mailbox.
        /// Some labels repeat, name the home mailbox, or name a missing message.
        /// Half of the stores have Mail's indexes.
        private func randomStore(using generator: inout SeededGenerator) throws -> MailStore {
            let store = try MailStore()
            var sql = """
                BEGIN;
                DELETE FROM messages;
                DELETE FROM labels;
                ALTER TABLE addresses ADD COLUMN comment TEXT;
                UPDATE addresses SET comment = 'Zoë' WHERE ROWID = 1;
                INSERT INTO mailboxes VALUES (3, 'imap://account/Three'), (4, 'imap://account/Four');
                CREATE TABLE recipients (ROWID INTEGER PRIMARY KEY, message INTEGER, type INTEGER, address INTEGER, position INTEGER);

                """
            let count = Int.random(in: 0 ... 120, using: &generator)
            for rowID in 1 ... max(count, 1) where count > 0 {
                let date = Int.random(in: 0 ..< 20, using: &generator) == 0 ? "NULL" : "\(Int.random(in: 1 ... 30, using: &generator))"
                // Mailbox 9 is missing, and so are subject 3 and address 3.
                let mailbox = [1, 1, 2, 3, 9].randomElement(using: &generator)!
                let subject = Int.random(in: 1 ... 3, using: &generator)
                let sender = Int.random(in: 1 ... 3, using: &generator)
                let read = Int.random(in: 0 ... 1, using: &generator)
                sql += "INSERT INTO messages VALUES (\(rowID), \(mailbox), \(subject), \(sender), \(date), \(read), 'id@example.com');\n"
                for _ in 0 ..< Int.random(in: 0 ... 3, using: &generator) {
                    let type = Int.random(in: 0 ... 2, using: &generator)
                    sql += "INSERT INTO recipients (message, type, address) VALUES (\(rowID), \(type), \(Int.random(in: 1 ... 3, using: &generator)));\n"
                }
            }
            for _ in 0 ..< Int.random(in: 0 ... 150, using: &generator) {
                sql += "INSERT INTO labels VALUES (\(Int.random(in: 1 ... count + 5, using: &generator)), \(Int.random(in: 1 ... 3, using: &generator)));\n"
            }
            if Bool.random(using: &generator) {
                sql += """
                    CREATE INDEX messages_date_received_index ON messages(date_received);
                    CREATE INDEX messages_mailbox_date_received_index ON messages(mailbox, date_received);
                    CREATE INDEX messages_sender_index ON messages(sender);
                    CREATE INDEX labels_mailbox_id_index ON labels(mailbox_id);
                    CREATE INDEX recipients_message_index ON recipients(message);

                    """
            }
            if Bool.random(using: &generator) { sql += "ANALYZE;\n" }
            try store.execute(sql + "COMMIT;")
            return store
        }

        /// Reads a message, or returns `nil` for one without a received date, which a page leaves out.
        private func message(_ row: Database.Row) throws -> Message? {
            row.double(5) == nil ? nil : try Message(row, store: "V10")
        }

        /// Creates a request with a mailbox and random other filters.
        private func randomRequest(using generator: inout SeededGenerator) -> Message.FetchRequest {
            var request = Message.FetchRequest(mailboxID: .v10(Int64.random(in: 1 ... 4, using: &generator)))
            func isIncluded() -> Bool { Int.random(in: 0 ..< 4, using: &generator) == 0 }
            if isIncluded() { request.sender = ["ALICE", "example", "no match"].randomElement(using: &generator) }
            if isIncluded() { request.recipient = ["bob", "ZOË", "example", "no match"].randomElement(using: &generator) }
            if isIncluded() { request.subject = ["budget", "o", "é"].randomElement(using: &generator) }
            if isIncluded() {
                request.homeMailboxIDs = Set((1 ... 9).filter { _ in Bool.random(using: &generator) }.map { .v10($0) })
            }
            if isIncluded() { request.startDate = Date(timeIntervalSince1970: Double(Int.random(in: 1 ... 15, using: &generator))) }
            if isIncluded() { request.endDate = Date(timeIntervalSince1970: Double(Int.random(in: 16 ... 31, using: &generator))) }
            if isIncluded() { request.isRead = Bool.random(using: &generator) }
            request.limit = [1, 2, 7, 30].randomElement(using: &generator)!
            return request
        }

        @Test("Both page statements return the same messages in the same order on every page", arguments: 1 ... 40 as ClosedRange<UInt64>)
        func pageStatementsMatch(seed: UInt64) throws {
            var generator = SeededGenerator(state: seed)
            let store = try randomStore(using: &generator)
            // The comparison does not depend on speed.
            let database = try Database(root: store.root, configuration: .init(queryTimeLimit: .seconds(10)))
            for _ in 0 ..< 25 {
                var request = randomRequest(using: &generator)
                let mailboxID = try #require(request.mailboxID)
                var seen: Set<Int64> = []
                while true {
                    let combined = try request.statement(matchesLabels: true, hasAddressNames: true)
                    let separate = try request.separatePageStatement(mailboxID: mailboxID, hasAddressNames: true)
                    let expected = try database.query(combined.sql, combined.bindings) { try message($0) }.compactMap { $0 }
                    let actual = try database.query(separate.sql, separate.bindings) { try message($0) }.compactMap { $0 }
                    try #require(actual == expected, "\(request)")
                    let indexed = try request.statement(matchesLabels: true, hasAddressNames: true, usesHomeIndex: true)
                    let fromIndex = try database.query(indexed.sql, indexed.bindings) { try message($0) }.compactMap { $0 }
                    try #require(fromIndex == expected, "\(request)")

                    // Follow the cursor as a caller does, until no page remains.
                    let page = expected.prefix(request.limit)
                    #expect(page.allSatisfy { seen.insert($0.id.rowID).inserted }, "\(request)")
                    guard expected.count > request.limit, let last = page.last else { break }
                    request.cursor = .init(after: last)
                }
            }
        }
    }
}
