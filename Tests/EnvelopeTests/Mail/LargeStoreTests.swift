import Foundation
import Testing

@testable import Envelope

extension MailTests {
    /// Searches of large mailboxes, measured in SQLite's virtual machine steps.
    ///
    /// Steps, unlike times, do not depend on other work of the computer.
    /// The default time limit of a statement allows about 5 million steps.
    @Suite
    struct LargeStoreTests {
        let store: MailStore

        init() throws {
            store = try MailStore()
            try store.execute(
                """
                DELETE FROM messages;
                DROP TABLE labels;
                CREATE TABLE labels (message_id INTEGER, mailbox_id INTEGER, PRIMARY KEY (message_id, mailbox_id)) WITHOUT ROWID;
                INSERT INTO mailboxes VALUES
                    (3, 'imap://account/Old'), (4, 'imap://account/Old%20Label'),
                    (5, 'imap://account/Large%20Label'), (6, 'imap://account/Empty');
                CREATE INDEX messages_date_received_index ON messages(date_received);
                CREATE INDEX messages_mailbox_date_received_index ON messages(mailbox, date_received);
                CREATE INDEX labels_mailbox_id_index ON labels(mailbox_id);
                """
            )
        }

        /// Adds messages with consecutive row identifiers, whose received dates equal them.
        private func addMessages(_ rowIDs: ClosedRange<Int>, mailbox: String) throws {
            try store.execute(
                """
                WITH RECURSIVE counter(n) AS (SELECT \(rowIDs.lowerBound) UNION ALL SELECT n + 1 FROM counter WHERE n < \(rowIDs.upperBound))
                INSERT INTO messages (ROWID, mailbox, subject, sender, date_received, read, message_id)
                    SELECT n, \(mailbox), 1, 1, n, 0, 'id@example.com' FROM counter;
                """
            )
        }

        /// Adds 200,000 messages.
        ///
        /// Messages 1 through 200 are the oldest, and their home is mailbox 3.
        /// The home of the other messages is mailbox 1 for odd rows and mailbox 2 for even rows.
        /// Mailbox 4 labels mailbox 1's 200 oldest messages, and mailbox 5 labels all 99,900 of them.
        /// Mailbox 6 is empty.
        private func addManyMessages() throws {
            try addMessages(1 ... 200_000, mailbox: "CASE WHEN n <= 200 THEN 3 WHEN n % 2 THEN 1 ELSE 2 END")
            try store.execute(
                """
                INSERT INTO labels SELECT ROWID, 5 FROM messages WHERE mailbox = 1;
                INSERT INTO labels SELECT ROWID, 4 FROM messages WHERE mailbox = 1 AND ROWID <= 600;
                """
            )
        }

        /// Opens a connection whose time limit does not stop a statement in these tests.
        private func openDatabase() throws -> Database {
            try Database(
                root: store.root,
                configuration: .init(queryTimeLimit: .seconds(60), snapshotTimeLimit: .seconds(60))
            )
        }

        /// The steps of a first attempt that reaches its limit, and of a small mailbox's statement after it.
        private let smallMailboxSteps = Database.combinedStepLimit + 50_000

        /// Returns the steps that a closure's statements run.
        private func steps(of database: Database, _ body: () throws -> Void) rethrows -> Int {
            let before = database.stepCount
            try body()
            return database.stepCount - before
        }

        /// Checks that a page, and optionally a count, runs few more steps than the combined statement alone.
        private func expectCombinedCost(
            _ request: Message.FetchRequest,
            includingCount: Bool = false,
            sourceLocation: SourceLocation = #_sourceLocation
        ) throws {
            let database = try openDatabase()
            let page = try request.statement(matchesLabels: true)
            let combinedPage = try steps(of: database) { try database.query(page.sql, page.bindings) { _ in } }
            let fetch = try steps(of: database) { _ = try database.fetch(request) }
            // The difference covers the statements that read the schema and find the mailbox.
            #expect(fetch < combinedPage + 500, sourceLocation: sourceLocation)

            guard includingCount else { return }
            let scope = Message.FetchRequest(mailboxID: request.mailboxID, homeMailboxIDs: request.homeMailboxIDs)
            let count = try scope.statement(matchesLabels: true, countOnly: true)
            let combinedCount = try steps(of: database) { try database.query(count.sql, count.bindings) { _ in } }
            let search = try steps(of: database) { _ = try database.search(request) }
            #expect(search < fetch + combinedCount + 500, sourceLocation: sourceLocation)
        }

        @Test("Counts of a small mailbox do not read a large store")
        func smallMailboxCounts() throws {
            try addManyMessages()
            let database = try openDatabase()
            // The date range keeps the page query short, so only the count depends on the size of the store.
            let recent = Date(timeIntervalSince1970: 199_900)
            for (rowID, count) in [(3, 200), (4, 200), (6, 0)] as [(Int64, Int)] {
                var indexed: Int?
                let steps = try steps(of: database) {
                    indexed = try database.search(.init(mailboxID: .v10(rowID), startDate: recent)).indexedMessageCount
                }
                #expect(indexed == count, "Mailbox \(rowID)")
                #expect(steps < smallMailboxSteps, "Mailbox \(rowID)")
            }
            #expect(try database.search(.init(mailboxID: .v10(5), startDate: recent)).indexedMessageCount == 99_900)
            let scoped = Message.FetchRequest(mailboxID: .v10(4), homeMailboxIDs: [.v10(2)], startDate: recent)
            #expect(try database.search(scoped).indexedMessageCount == 0)
        }

        @Test("A page of a small or old mailbox does not read a large store")
        func smallMailboxPages() throws {
            try addManyMessages()
            let database = try openDatabase()
            // Mailbox 3 is the home of its messages, and mailbox 4 is a label of mailbox 1's messages.
            for (rowID, expected) in [
                (3, Array((1 ... 200).reversed())), (4, (201 ... 600).filter { $0 % 2 == 1 }.reversed()), (6, []),
            ] as [(Int64, [Int64])] {
                var request = Message.FetchRequest(mailboxID: .v10(rowID), limit: 100)
                var pages: [Int64] = []
                repeat {
                    var page: [Message] = []
                    let steps = try steps(of: database) { page = try database.fetch(request) }
                    #expect(steps < smallMailboxSteps, "Mailbox \(rowID)")
                    pages += page.map(\.id.rowID)
                    request.cursor = page.count == 100 ? page.last.map(Message.FetchRequest.Cursor.init(after:)) : nil
                } while request.cursor != nil
                #expect(pages == expected, "Mailbox \(rowID)")

                for filtered in [
                    Message.FetchRequest(sender: "no match", mailboxID: .v10(rowID)),
                    .init(mailboxID: .v10(rowID), isRead: true),
                    .init(mailboxID: .v10(rowID), homeMailboxIDs: [.v10(2)]),
                ] {
                    var page: [Message] = []
                    let steps = try steps(of: database) { page = try database.fetch(filtered) }
                    #expect(page.isEmpty, "\(filtered)")
                    #expect(steps < smallMailboxSteps, "\(filtered)")
                }
            }
        }

        @Test("A page of a mailbox with many labels does not read every label")
        func largeLabelPage() throws {
            try addManyMessages()
            try expectCombinedCost(.init(mailboxID: .v10(5), startDate: Date(timeIntervalSince1970: 199_900)))
            let database = try openDatabase()
            var page: [Message] = []
            let steps = try steps(of: database) { page = try database.fetch(.init(mailboxID: .v10(5))) }
            #expect(page.map(\.id.rowID) == (0 ..< 30).map { 199_999 - 2 * $0 })
            #expect(steps < 10_000)
        }

        @Test("A search that both limited statements leave unfinished still finishes")
        func searchBeyondStepLimits() throws {
            // The sender's only message is the oldest one of a mailbox that labels every message.
            try addMessages(1 ... 400_000, mailbox: "1")
            try store.execute(
                """
                INSERT INTO labels SELECT ROWID, 5 FROM messages;
                UPDATE messages SET sender = 2 WHERE ROWID = 1;
                """
            )
            let database = try openDatabase()
            let request = Message.FetchRequest(sender: "bob", mailboxID: .v10(5))
            var page: [Message] = []
            let steps = try steps(of: database) { page = try database.fetch(request) }
            #expect(page.map(\.id.rowID) == [1])
            // The last statement runs in full after both limits.
            let combined = try request.statement(matchesLabels: true)
            let combinedSteps = try self.steps(of: database) { try database.query(combined.sql, combined.bindings) { _ in } }
            let limits = Database.combinedStepLimit + Database.separateStepLimit
            #expect(steps > limits + combinedSteps - 1000)
            #expect(steps < limits + combinedSteps + 10_000)
        }

        @Test("A search finishes when its separate statement reaches the time limit")
        func searchBeyondSeparateTimeLimit() throws {
            // Mailbox 1 has 20,000 old messages with a subject of 1 MB, which is slow to search but takes few steps.
            // Its labels are 31 messages with the subject "Other", older than 43,969 messages of mailbox 2.
            try addMessages(1 ... 64_000, mailbox: "CASE WHEN n <= 20000 THEN 1 ELSE 2 END")
            try store.execute(
                """
                INSERT INTO subjects VALUES (3, hex(zeroblob(500000)));
                UPDATE messages SET subject = 3 WHERE mailbox = 1;
                UPDATE messages SET subject = 2 WHERE ROWID BETWEEN 20001 AND 20031;
                INSERT INTO labels SELECT ROWID, 1 FROM messages WHERE ROWID BETWEEN 20001 AND 20031;
                """
            )
            let database = try Database(
                root: store.root,
                configuration: .init(queryTimeLimit: .seconds(1), snapshotTimeLimit: .seconds(60))
            )
            let request = Message.FetchRequest(subject: "other", mailboxID: .v10(1))
            let separate = try request.separatePageStatement(mailboxID: .v10(1))
            #expect(throws: MailError.queryTimedOut) { try database.query(separate.sql, separate.bindings) { _ in } }
            #expect(try database.fetch(request).map(\.id.rowID) == (0 ..< 30).map { 20_031 - $0 })
        }

        @Test("A page after a late cursor does not read the pages before it", arguments: [nil, 5] as [Int64?])
        func lateCursor(rowID: Int64?) throws {
            try addMessages(1 ... 100_000, mailbox: "1")
            try store.execute("INSERT INTO labels SELECT ROWID, 5 FROM messages;")
            let database = try openDatabase()
            let request = Message.FetchRequest(
                mailboxID: rowID.map { .v10($0) },
                limit: 2,
                cursor: Message.FetchRequest.Cursor("V10:8200.0:8200")
            )
            var page: [Message] = []
            let steps = try steps(of: database) { page = try database.fetch(request) }
            #expect(page.map(\.id.rowID) == [8199, 8198])
            #expect(steps < 1000)
        }

        @Test("A search of all mail that matches nothing runs one statement, without extra work for each message")
        func searchWithoutMatches() throws {
            try addMessages(1 ... 84_000, mailbox: "1 + n % 2")
            let database = try openDatabase()
            // The statement of Envelope 0.5.0.
            let statement = """
                SELECT m.ROWID, m.mailbox, b.url, s.subject, a.address, m.date_received, m.read, m.message_id
                FROM messages m
                JOIN mailboxes b ON b.ROWID = m.mailbox
                LEFT JOIN subjects s ON s.ROWID = m.subject
                LEFT JOIN addresses a ON a.ROWID = m.sender
                WHERE instr(lower(COLUMN), lower(?)) > 0
                ORDER BY m.date_received DESC, m.ROWID DESC LIMIT ?
                """
            for (column, request) in [
                ("a.address", Message.FetchRequest(sender: "no match")), ("s.subject", .init(subject: "no match")),
            ] {
                let sql = statement.replacingOccurrences(of: "COLUMN", with: column)
                let earlier = try steps(of: database) { try database.query(sql, [.text("no match"), .integer(31)]) { _ in } }
                var page: [Message] = []
                let steps = try steps(of: database) { page = try database.fetch(request) }
                #expect(page.isEmpty)
                #expect(steps < earlier + 500, "\(column)")
            }
        }

        @Test("Recent label matches do not make a page test every home message")
        func recentLabelMatches() throws {
            // Mailbox 1 has 60,000 old messages with eight recipients each; its labels are the newest messages, to Bob.
            try addMessages(1 ... 60_000, mailbox: "1")
            try addMessages(60_001 ... 60_031, mailbox: "2")
            try store.execute(
                """
                INSERT INTO labels SELECT ROWID, 1 FROM messages WHERE mailbox = 2;
                CREATE TABLE recipients (ROWID INTEGER PRIMARY KEY, message INTEGER, type INTEGER, address INTEGER);
                WITH RECURSIVE counter(n) AS (SELECT 0 UNION ALL SELECT n + 1 FROM counter WHERE n < 479999)
                INSERT INTO recipients (message, type, address) SELECT 1 + n / 8, 0, 1 FROM counter;
                INSERT INTO recipients (message, type, address) SELECT ROWID, 0, 2 FROM messages WHERE mailbox = 2;
                CREATE INDEX recipients_message_index ON recipients(message);
                """
            )
            try expectCombinedCost(.init(recipient: "bob", mailboxID: .v10(1)))
        }

        @Test("A short date range does not read every label", arguments: [false, true])
        func shortDateRange(hasLabelIndex: Bool) throws {
            try addMessages(1 ... 20_000, mailbox: "1")
            try store.execute("INSERT INTO labels SELECT ROWID, 4 FROM messages;")
            if !hasLabelIndex { try store.execute("DROP INDEX labels_mailbox_id_index") }
            for rowID in [4, 6] as [Int64] {
                try expectCombinedCost(.init(mailboxID: .v10(rowID), startDate: Date(timeIntervalSince1970: 19_999)))
            }
        }

        @Test("A page of whole accounts stops when it is full, and one of an old account finishes", arguments: [true, false])
        func homeMailboxPages(hasStatistics: Bool) throws {
            try addManyMessages()
            if hasStatistics { try store.execute("ANALYZE;") }
            let database = try openDatabase()
            for (mailboxID, homeRowIDs, newest, limit) in [
                (nil, [1, 2], 200_000, 5000), (nil, [1, 2, 3, 4, 5, 6], 200_000, 5000), (.v10(5), [1, 2], 199_999, 5000),
                (nil, [3], 200, smallMailboxSteps), (.v10(4), [1, 2], 599, smallMailboxSteps),
            ] as [(Mailbox.ID?, [Int64], Int64, Int)] {
                let request = Message.FetchRequest(mailboxID: mailboxID, homeMailboxIDs: Set(homeRowIDs.map { .v10($0) }))
                var page: [Message] = []
                let steps = try steps(of: database) { page = try database.fetch(request) }
                #expect(page.first?.id.rowID == newest, "\(homeRowIDs)")
                #expect(page.count == 30, "\(homeRowIDs)")
                #expect(steps < limit, "\(homeRowIDs)")
            }
        }

        @Test("Only the time limit stops the index statement of a search of whole accounts")
        func homeMailboxSearchBeyondStepLimit() throws {
            // Mailbox 3 has the 60,000 oldest messages, with five recipients each.
            try addMessages(1 ... 200_000, mailbox: "CASE WHEN n <= 60000 THEN 3 ELSE 1 END")
            try store.execute(
                """
                CREATE TABLE recipients (ROWID INTEGER PRIMARY KEY, message INTEGER, type INTEGER, address INTEGER);
                INSERT INTO recipients (message, type, address)
                    SELECT m.ROWID, 0, 1 FROM messages m JOIN (VALUES (1), (2), (3), (4), (5)) WHERE m.mailbox = 3;
                CREATE INDEX recipients_message_index ON recipients(message);
                """
            )
            let database = try openDatabase()
            let request = Message.FetchRequest(recipient: "no match", homeMailboxIDs: [.v10(3)])
            let indexed = try request.statement(matchesLabels: true, usesHomeIndex: true)
            let indexedSteps = try steps(of: database) { try database.query(indexed.sql, indexed.bindings) { _ in } }
            #expect(indexedSteps > Database.separateStepLimit)
            var page: [Message] = []
            let steps = try steps(of: database) { page = try database.fetch(request) }
            #expect(page.isEmpty)
            #expect(steps < Database.combinedStepLimit + indexedSteps + 5000)
        }

        @Test("The index statement starts from the home mailboxes of an account with most of the mailboxes", arguments: [true, false])
        func manyHomeMailboxes(hasStatistics: Bool) throws {
            // Mailboxes 11 through 70 have the 1,200 oldest messages.
            try addMessages(1 ... 200_000, mailbox: "CASE WHEN n <= 1200 THEN 11 + n % 60 ELSE 1 END")
            try store.execute(
                """
                WITH RECURSIVE counter(n) AS (SELECT 11 UNION ALL SELECT n + 1 FROM counter WHERE n < 70)
                INSERT INTO mailboxes SELECT n, 'imap://other/' || n FROM counter;
                """
            )
            if hasStatistics { try store.execute("ANALYZE;") }
            let database = try openDatabase()
            let request = Message.FetchRequest(homeMailboxIDs: Set((11 ... 70).map { .v10($0) }))
            let indexed = try request.statement(matchesLabels: true, usesHomeIndex: true)
            var rowIDs: [Int64?] = []
            let steps = try steps(of: database) {
                rowIDs = try database.query(indexed.sql, indexed.bindings) { $0.integer(0) }
            }
            #expect(rowIDs == (0 ... 30).map { 1200 - $0 })
            #expect(steps < 100_000)
        }

        @Test("A count in a small home mailbox does not read every label")
        func smallHomeMailboxCount() throws {
            try addMessages(1 ... 30_000, mailbox: "1")
            try addMessages(30_001 ... 30_100, mailbox: "3")
            try store.execute("INSERT INTO labels SELECT ROWID, 4 FROM messages WHERE mailbox = 1;")
            let database = try openDatabase()
            let request = Message.FetchRequest(mailboxID: .v10(4), homeMailboxIDs: [.v10(3)])
            let fetch = try steps(of: database) { _ = try database.fetch(request) }
            var count: Int?
            let search = try steps(of: database) { count = try database.search(request).indexedMessageCount }
            #expect(count == 0)
            #expect(search - fetch < 5000)
        }
    }
}
