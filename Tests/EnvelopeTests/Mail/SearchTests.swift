import Foundation
import Testing

@testable import Envelope

extension MailTests {
    @Suite
    struct SearchTests {
        let store: MailStore

        init() throws {
            store = try MailStore()
        }

        @Test("Search filters and pagination apply, and the live WAL is visible")
        func searchFiltersPaginationAndLiveWAL() throws {
            let database = try Database(root: store.root)
            #expect(try database.fetch(.init()).map(\.id.rowID) == [3, 2, 1])
            var query = Message.FetchRequest()
            query.sender = "ALICE"
            query.subject = "%"
            query.mailboxID = .v10(1)
            query.startDate = Date(timeIntervalSince1970: 100)
            query.endDate = Date(timeIntervalSince1970: 200)
            query.isRead = false
            #expect(try database.fetch(query).map(\.id.rowID) == [1])
            query.endDate = Date(timeIntervalSince1970: 201)
            query.isRead = true
            #expect(try database.fetch(query).map(\.id.rowID) == [2])
            query = .init()
            query.limit = 1
            query.cursor = try database.search(query).nextCursor
            #expect(try database.fetch(query).map(\.id.rowID) == [2])
            try store.execute("INSERT INTO messages VALUES(4,1,1,1,400,0,'four@example.com')")
            #expect(try database.fetch(.init()).first?.id.rowID == 4)
            query.limit = 101
            #expect(throws: (any Error).self) { try database.fetch(query) }
            query = .init()
            query.sender = "' OR 1=1 --"
            #expect(try database.fetch(query).isEmpty)
        }

        @Test(
            "Invalid requests fail validation",
            arguments: [
                (Message.FetchRequest(limit: 0), Message.FetchRequest.ValidationError.limitOutOfRange),
                (Message.FetchRequest(limit: Message.FetchRequest.maximumLimit + 1), .limitOutOfRange),
                (Message.FetchRequest(startDate: Date(timeIntervalSince1970: 200), endDate: Date(timeIntervalSince1970: 200)), .invalidDateRange),
                (Message.FetchRequest(startDate: Date(timeIntervalSince1970: 300), endDate: Date(timeIntervalSince1970: 200)), .invalidDateRange),
            ]
        )
        func invalidRequestsFailValidation(request: Message.FetchRequest, expected: Message.FetchRequest.ValidationError) throws {
            let database = try Database(root: store.root)
            #expect(throws: expected) { try database.fetch(request) }
            #expect(throws: expected) { try database.search(request) }
        }

        @Test("A new request uses the default limit and no filters")
        func newRequestDefaults() {
            let request = Message.FetchRequest()
            #expect(request.limit == Message.FetchRequest.defaultLimit)
            #expect(request.limit == 30)
            #expect(Message.FetchRequest.maximumLimit == 100)
            #expect(request.cursor == nil)
            #expect(request.sender == nil && request.recipient == nil && request.subject == nil && request.mailboxID == nil)
            #expect(request.startDate == nil && request.endDate == nil && request.isRead == nil)
        }

        @Test("Cursors page through results without gaps or repeats")
        func cursorsPageWithoutGapsOrRepeats() throws {
            // Messages 4 and 5 share message 3's received date, so the row identifier breaks the tie.
            try store.execute("INSERT INTO messages VALUES (4,1,1,1,300,0,'four@example.com'), (5,2,1,1,300,0,'five@example.com')")
            let database = try Database(root: store.root)
            var request = Message.FetchRequest(limit: 2)
            var pages: [[Int64]] = []
            repeat {
                let page = try database.search(request)
                pages.append(page.records.map(\.id.rowID))
                #expect(page.nextCursor == page.records.last.map(Message.FetchRequest.Cursor.init(after:)) || page.nextCursor == nil)
                if pages.count == 1 {
                    // Mail that arrives between pages does not shift later pages.
                    try store.execute("INSERT INTO messages VALUES (6,1,1,1,600,0,'six@example.com')")
                }
                request.cursor = page.nextCursor
            } while request.cursor != nil
            #expect(pages == [[5, 4], [3, 2], [1]])

            // A page that ends exactly at the last match has no next cursor.
            request = .init(limit: 3)
            request.cursor = try database.search(.init(limit: 3)).nextCursor
            let last = try database.search(request)
            #expect(last.records.map(\.id.rowID) == [3, 2, 1])
            #expect(last.nextCursor == nil)
        }

        @Test("Cursors round-trip through strings, and reject another store")
        func cursorStringFormAndStore() throws {
            let database = try Database(root: store.root)
            let page = try database.search(.init(limit: 1))
            let cursor = try #require(page.nextCursor)
            #expect(cursor.description == "V10:300.0:3")
            #expect(Message.FetchRequest.Cursor(cursor.description) == cursor)
            #expect(Message.FetchRequest.Cursor(after: page.records[0]) == cursor)
            for invalid in ["", "V10:300", ":300:3", "V10:x:3", "V10:300:0", "V10:inf:3", "V10:300:3:4"] {
                #expect(Message.FetchRequest.Cursor(invalid) == nil, "\(invalid)")
            }
            let stale = Message.FetchRequest(cursor: Message.FetchRequest.Cursor("V9:300.0:3"))
            #expect(throws: MailError.storeChanged) { try database.fetch(stale) }
            #expect(throws: MailError.storeChanged) { try database.search(stale) }
        }

        @Test("Substring search ignores case beyond ASCII")
        func substringSearchIgnoresCaseBeyondASCII() throws {
            try store.execute(
                """
                INSERT INTO subjects VALUES (3, 'École d''été');
                INSERT INTO addresses VALUES (3, 'ÉLODIE@example.com');
                INSERT INTO messages VALUES (4,1,3,3,400,0,'four@example.com');
                """
            )
            let database = try Database(root: store.root)
            #expect(try database.fetch(.init(subject: "école")).map(\.id.rowID) == [4])
            #expect(try database.fetch(.init(subject: "D'ÉTÉ")).map(\.id.rowID) == [4])
            #expect(try database.fetch(.init(sender: "élodie")).map(\.id.rowID) == [4])
            #expect(try database.fetch(.init(subject: "ecole")).map(\.id.rowID) == [])
            #expect(try database.fetch(.init(sender: "ALICE")).map(\.id.rowID) == [2, 1])
        }

        @Test("Received dates and date ranges use the Unix epoch")
        func receivedDateAndRangeUseUnixEpoch() throws {
            // Use literal timestamps and independently parsed calendar dates so the
            // fixture cannot hide an epoch change in both decoding and filtering.
            try store.execute(
                """
                INSERT INTO messages VALUES
                    (4,1,1,1,1704067199,0,'before@example.com'),
                    (5,1,1,1,1704067200,0,'start@example.com'),
                    (6,1,1,1,1704153599,0,'last@example.com'),
                    (7,1,1,1,1704153600,0,'end@example.com');
                """
            )
            let formatter = ISO8601DateFormatter()
            let start = try #require(formatter.date(from: "2024-01-01T00:00:00Z"))
            let end = try #require(formatter.date(from: "2024-01-02T00:00:00Z"))
            let database = try Database(root: store.root)
            let record = try #require(database.fetch(.init(rowID: 5)).first)
            #expect(record.date == start)
            #expect(record.date.formatted(.iso8601) == "2024-01-01T00:00:00Z")

            var request = Message.FetchRequest()
            request.startDate = start
            request.endDate = end
            #expect(try database.fetch(request).map(\.id.rowID) == [6, 5])
            request.endDate = nil
            #expect(try database.fetch(request).map(\.id.rowID) == [7, 6, 5])
            request.startDate = nil
            request.endDate = end
            #expect(try database.fetch(request).map(\.id.rowID) == [6, 5, 4, 3, 2, 1])
        }

        @Test("The default and maximum limits apply, and the connection is read-only")
        func defaultAndMaximumLimits() throws {
            try store.execute(
                """
                WITH RECURSIVE numbers(n) AS (SELECT 4 UNION ALL SELECT n+1 FROM numbers WHERE n<110)
                INSERT INTO messages SELECT n,1,1,1,400+n,0,'id@example.com' FROM numbers;
                """
            )
            let database = try Database(root: store.root)
            #expect(try database.fetch(.init()).count == 30)
            var request = Message.FetchRequest()
            request.limit = 100
            #expect(try database.fetch(request).count == 100)
            #expect(throws: (any Error).self) { try database.query("DELETE FROM messages") { _ in } }
            #expect(try database.mailboxes().count == 2)
        }

        @Test("A listed mailbox identifier works as a search filter")
        func listedMailboxIdentifierWorksAsSearchFilter() throws {
            let database = try Database(root: store.root)
            let listed = try #require(database.mailboxes().first { $0.id.rowID == 1 })
            let request = Message.FetchRequest(mailboxID: listed.id)
            #expect(try database.fetch(request).map(\.id.rowID) == [3, 2, 1])
            #expect(listed.name == "Inbox.mbox")
            #expect(throws: MailError.mailboxNotFound) { try database.search(.init(mailboxID: .v10(999))) }
            // A mailbox identifier from another store names a different mailbox.
            #expect(throws: MailError.storeChanged) {
                try database.search(.init(mailboxID: Mailbox.ID("V9:1")))
            }
            #expect(listed.id.description == "V10:1")
        }

        @Test("A home mailbox filter returns only messages at home in the listed mailboxes")
        func homeMailboxFilterMatchesHomeMailboxes() throws {
            let database = try Database(root: store.root)
            #expect(try database.fetch(.init(homeMailboxIDs: [.v10(1)])).map(\.id.rowID) == [3, 1])
            #expect(try database.fetch(.init(homeMailboxIDs: [.v10(2)])).map(\.id.rowID) == [2])
            #expect(try database.fetch(.init(homeMailboxIDs: [.v10(1), .v10(2)])).map(\.id.rowID) == [3, 2, 1])
            // A mailbox that is not in the index is allowed and matches nothing.
            #expect(try database.fetch(.init(homeMailboxIDs: [.v10(999)])).isEmpty)
        }

        @Test("An empty home mailbox filter matches no messages")
        func emptyHomeMailboxFilterMatchesNothing() throws {
            let database = try Database(root: store.root)
            let result = try database.search(.init(homeMailboxIDs: []))
            #expect(result.records.isEmpty)
            #expect(result.indexedMessageCount == 0)
        }

        @Test("A home mailbox filter combines with a mailbox filter")
        func homeMailboxFilterCombinesWithMailboxFilter() throws {
            let database = try Database(root: store.root)
            // Mailbox 1 holds messages 1 and 3 and labels message 2, whose home is mailbox 2.
            let request = Message.FetchRequest(mailboxID: .v10(1), homeMailboxIDs: [.v10(2)])
            #expect(try database.fetch(request).map(\.id.rowID) == [2])
            #expect(try database.search(request).indexedMessageCount == 1)
        }

        @Test("A home mailbox filter scopes the indexed message count")
        func homeMailboxFilterScopesTheCount() throws {
            let database = try Database(root: store.root)
            let result = try database.search(.init(subject: "No match", homeMailboxIDs: [.v10(1)]))
            #expect(result.records.isEmpty)
            #expect(result.indexedMessageCount == 2)
        }

        @Test("A home mailbox filter pages with a cursor")
        func homeMailboxFilterPagesWithCursor() throws {
            // Messages 4, 5, and 6 share message 3's received date; message 5 is at home in mailbox 2.
            try store.execute(
                """
                INSERT INTO messages VALUES (4,1,1,1,300,0,'four@example.com'),
                (5,2,1,1,300,0,'five@example.com'), (6,1,1,1,300,0,'six@example.com')
                """
            )
            let database = try Database(root: store.root)
            var request = Message.FetchRequest(homeMailboxIDs: [.v10(1)], limit: 2)
            var pages: [[Int64]] = []
            repeat {
                let page = try database.search(request)
                pages.append(page.records.map(\.id.rowID))
                #expect(page.indexedMessageCount == 4)
                request.cursor = page.nextCursor
            } while request.cursor != nil
            #expect(pages == [[6, 4], [3, 1]])
        }

        @Test("A home mailbox from another store is rejected")
        func homeMailboxFromAnotherStoreIsRejected() throws {
            let database = try Database(root: store.root)
            let other = try #require(Mailbox.ID("V9:1"))
            #expect(throws: MailError.storeChanged) { try database.fetch(.init(homeMailboxIDs: [.v10(1), other])) }
        }

        @Test("Home mailbox identifiers are bound in ascending order")
        func homeMailboxIdentifiersAreBound() throws {
            let request = Message.FetchRequest(homeMailboxIDs: [.v10(7), .v10(3)])
            let (sql, bindings) = try request.statement(matchesLabels: true, countOnly: true)
            #expect(sql.contains("m.mailbox IN (?, ?)"))
            #expect(bindings.map { "\($0)" } == ["\(Database.Binding.integer(3))", "\(Database.Binding.integer(7))"])
            let empty = Message.FetchRequest(homeMailboxIDs: [])
            #expect(try empty.statement(matchesLabels: true, countOnly: true).sql.contains("WHERE 0"))
        }

        @Test("Search results report the local index coverage of their scope")
        func searchExplainsLocalIndexCoverage() throws {
            let database = try Database(root: store.root)
            // A label and home membership must count the message only once.
            try store.execute("INSERT INTO labels VALUES (1,1), (2,1)")
            var request = Message.FetchRequest(subject: "No match", mailboxID: .v10(1))
            var result = try database.search(request)
            #expect(result.records.count == 0)
            #expect(result.indexedMessageCount == 3)
            #expect(result.request == request)

            request.subject = nil
            request.cursor = Message.FetchRequest.Cursor("V10:0.0:1")
            result = try database.search(request)
            #expect(result.records.count == 0)
            #expect(result.indexedMessageCount == 3)

            try store.execute("INSERT INTO mailboxes VALUES (3, 'imap://account/Empty')")
            result = try database.search(.init(mailboxID: .v10(3)))
            #expect(result.indexedMessageCount == 0)
            #expect(result.request.mailboxID == .v10(3))

            try store.execute("DROP TABLE labels")
            result = try database.search(.init(mailboxID: .v10(1)))
            #expect(result.indexedMessageCount == 2)
            result = try database.search(.init())
            #expect(result.indexedMessageCount == 3)
        }

        @Test("Scope counts include home and label membership once", arguments: [false, true])
        func scopeCounts(labels: Bool) throws {
            try store.execute("INSERT INTO mailboxes VALUES (3, 'imap://account/Empty')")
            if labels {
                // The fixtures allow duplicate labels and overlap with home membership.
                try store.execute("INSERT INTO labels VALUES (1,1), (2,1), (2,1)")
            } else {
                try store.execute("DROP TABLE labels")
            }
            let database = try Database(root: store.root)
            let counts = labels ? [3, 3, 1, 0] : [3, 2, 1, 0]
            for (mailboxID, count) in zip([nil, .v10(1), .v10(2), .v10(3)] as [Mailbox.ID?], counts) {
                let request = Message.FetchRequest(
                    sender: "ALICE",
                    subject: "Budget",
                    mailboxID: mailboxID,
                    startDate: Date(timeIntervalSince1970: 200),
                    endDate: Date(timeIntervalSince1970: 201),
                    isRead: true,
                    limit: 1
                )
                let result = try database.search(request)
                #expect(result.indexedMessageCount == count)
                #expect(result.records.map(\.id.rowID) == (mailboxID == .v10(3) || (!labels && mailboxID == .v10(1)) ? [] : [2]))
                #expect(result.nextCursor == nil)
                #expect(result.request == request)
            }
        }

        @Test("Scope counts exclude messages whose home mailbox is missing", arguments: [false, true])
        func scopeCountsExcludeMissingMailboxes(labels: Bool) throws {
            try store.execute(
                """
                INSERT INTO messages VALUES (4,999,1,1,400,0,'orphan@example.com'), (5,1,999,999,500,0,'missing-metadata@example.com');
                INSERT INTO labels VALUES (4,1);
                """
            )
            if !labels {
                try store.execute("DROP TABLE labels")
            }
            let database = try Database(root: store.root)
            let scopes: [(Mailbox.ID?, [Int64])] = [
                (nil, [5, 3, 2, 1]),
                (.v10(1), labels ? [5, 3, 2, 1] : [5, 3, 1]),
                (.v10(2), [2]),
            ]
            for (mailboxID, expectedIDs) in scopes {
                let result = try database.search(.init(mailboxID: mailboxID))
                #expect(result.records.map(\.id.rowID) == expectedIDs)
                #expect(result.nextCursor == nil)
                #expect(result.indexedMessageCount == expectedIDs.count)
                #expect(result.indexedMessageCount == result.records.count)
            }
        }

        @Test("A message without a received date does not make its page fail")
        func messageWithoutReceivedDate() throws {
            try store.execute("INSERT INTO messages VALUES (4,1,1,1,NULL,0,'four@example.com')")
            let database = try Database(root: store.root)
            // With a limit of 3, message 4 would be the extra row that shows whether another page follows.
            for (mailboxID, limit) in [(nil, 3), (nil, 30), (.v10(1), 3), (.v10(1), 30)] as [(Mailbox.ID?, Int)] {
                let result = try database.search(.init(mailboxID: mailboxID, limit: limit))
                #expect(result.records.map(\.id.rowID) == [3, 2, 1])
                #expect(result.nextCursor == nil)
                // The count does not read dates, so that it stays fast.
                #expect(result.indexedMessageCount == 4)
            }
        }

        @Test("Mailboxes report accounts from the account map, and tolerate missing metadata")
        func accountLabelsAndMissingMetadata() throws {
            let first = "11111111-1111-4111-8111-111111111111"
            let second = "22222222-2222-4222-8222-222222222222"
            let third = "33333333-3333-4333-8333-333333333333"
            try store.execute(
                """
                UPDATE mailboxes SET url = 'imap://\(first)/INBOX' WHERE ROWID = 1;
                UPDATE mailboxes SET url = 'imap://\(second)/INBOX' WHERE ROWID = 2;
                INSERT INTO mailboxes VALUES (3, 'imap://\(third)/INBOX');
                INSERT INTO mailboxes VALUES (4, '\(store.version.appendingPathComponent(first + "/Archive.mbox").absoluteString)');
                """
            )
            let database = try Database(root: store.root)
            #expect(try database.mailboxes().allSatisfy { $0.account?.email == nil })
            let metadata = store.accountsMap
            let entries: [String: Any] = [
                first: ["AccountURL": "imap://personal%2Bmail%40example.com@imap.example.com/"],
                second: ["AccountURL": "imap://work%40example.com/"],
                third: ["AccountURL": "imap://username@imap.example.com/"],
                "invalid-entry": "not an account",
            ]
            try store.writeAccountsMap(entries)
            let mailboxes = try database.mailboxes()
            let personal = try #require(mailboxes.first { $0.id.rowID == 1 })
            let work = try #require(mailboxes.first { $0.id.rowID == 2 })
            #expect(personal.name == work.name)
            #expect(personal.account?.email == "personal+mail@example.com")
            #expect(work.account?.email == "work@example.com")
            #expect(mailboxes.first { $0.id.rowID == 3 }?.account?.id == third)
            #expect(mailboxes.first { $0.id.rowID == 3 }?.account?.email == nil)
            #expect(mailboxes.first { $0.id.rowID == 4 }?.account?.email == "personal+mail@example.com")

            try Data("invalid plist".utf8).write(to: metadata)
            #expect(try database.mailboxes().allSatisfy { $0.account?.email == nil })
            try FileManager.default.removeItem(at: metadata)
            let outside = store.root.appendingPathComponent("Outside.plist")
            try PropertyListSerialization.data(fromPropertyList: entries, format: .xml, options: 0).write(to: outside)
            try FileManager.default.createSymbolicLink(at: metadata, withDestinationURL: outside)
            #expect(try database.mailboxes().allSatisfy { $0.account?.email == nil })
        }

        @Test("Identifiers round-trip through strings and find their message")
        func identifierRoundTripAndLookup() throws {
            let database = try Database(root: store.root)
            let record = try #require(database.fetch(.init()).first)
            #expect(record.id.description == "V10:1:3")
            #expect(Message.Identifier("V10:1:3") == record.id)
            #expect(try database.record(for: record.id).id.rowID == 3)
            for invalid in ["", "V10:1", "V10:1:3:4", ":1:3", "V10:0:3", "V10:1:-3", "V10:x:3"] {
                #expect(Message.Identifier(invalid) == nil, "\(invalid)")
            }
            #expect(throws: MailError.storeChanged) {
                try database.record(for: .init(store: "V9", mailboxID: 1, rowID: 3))
            }
            // A label gives mailbox membership in search, but the identifier names the home mailbox.
            #expect(throws: MailError.messageNotFound) {
                try database.record(for: .init(store: "V10", mailboxID: 1, rowID: 2))
            }
        }
    }
}
