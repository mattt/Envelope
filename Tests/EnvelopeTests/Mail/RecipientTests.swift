import Foundation
import Testing

@testable import Envelope

extension MailTests {
    @Suite
    struct RecipientTests {
        let store: MailStore

        /// Adds display names and a recipient table to the synthetic store.
        ///
        /// Recipient types follow Mail: 0 is To, 1 is Cc, and 2 is Bcc.
        /// Message 3 has Carol in To, message 2 has Dave in Cc,
        /// and message 1 has Erin in Bcc.
        init() throws {
            store = try MailStore()
            try store.execute(
                """
                ALTER TABLE addresses ADD COLUMN comment TEXT;
                UPDATE addresses SET comment = 'Alice Archer' WHERE ROWID = 1;
                UPDATE addresses SET comment = '' WHERE ROWID = 2;
                INSERT INTO addresses VALUES
                    (3, 'carol@example.com', 'Carol Carter'),
                    (4, 'dave@example.net', 'Dave Davis'),
                    (5, 'erin@example.org', 'Erin Evans');
                CREATE TABLE recipients (ROWID INTEGER PRIMARY KEY, message INTEGER, type INTEGER, address INTEGER, position INTEGER);
                INSERT INTO recipients (message, type, address, position) VALUES
                    (3, 0, 3, 0), (2, 1, 4, 0), (1, 2, 5, 0);
                """
            )
        }

        @Test("A recipient filter matches To and Cc recipients by address or name, ignoring case")
        func recipientFilterMatchesToAndCc() throws {
            let database = try Database(root: store.root)
            #expect(try database.fetch(.init(recipient: "CAROL@")).map(\.id.rowID) == [3])
            #expect(try database.fetch(.init(recipient: "carter")).map(\.id.rowID) == [3])
            #expect(try database.fetch(.init(recipient: "example.net")).map(\.id.rowID) == [2])
            #expect(try database.fetch(.init(recipient: "dave davis")).map(\.id.rowID) == [2])
            #expect(try database.fetch(.init(recipient: "example")).map(\.id.rowID) == [3, 2])
            // The sender of every message is not one of its recipients.
            #expect(try database.fetch(.init(recipient: "alice")).isEmpty)
            #expect(try database.fetch(.init(sender: "bob", recipient: "carol")).map(\.id.rowID) == [3])
            #expect(try database.fetch(.init(recipient: "' OR 1=1 --")).isEmpty)
        }

        @Test("A recipient filter does not match Bcc recipients")
        func recipientFilterExcludesBcc() throws {
            let database = try Database(root: store.root)
            #expect(try database.fetch(.init(recipient: "erin")).isEmpty)
            #expect(try database.fetch(.init(recipient: "Evans")).isEmpty)
        }

        @Test("A recipient filter ignores case beyond ASCII")
        func recipientFilterIgnoresCaseBeyondASCII() throws {
            try store.execute(
                """
                INSERT INTO addresses VALUES (6, 'zoe@example.com', 'ZOË Zimmer');
                INSERT INTO recipients (message, type, address, position) VALUES (1, 0, 6, 0);
                """
            )
            let database = try Database(root: store.root)
            #expect(try database.fetch(.init(recipient: "zoë")).map(\.id.rowID) == [1])
        }

        @Test("Messages with several matching recipients appear once on each page")
        func severalMatchingRecipientsPageOnce() throws {
            // Messages 4 and 5 share message 3's received date, and each has To and Cc matches.
            try store.execute(
                """
                INSERT INTO messages VALUES (4,1,1,1,300,0,'four@example.com'), (5,2,1,1,300,0,'five@example.com');
                INSERT INTO recipients (message, type, address, position) VALUES
                    (3, 1, 4, 1), (3, 1, 5, 2),
                    (4, 0, 3, 0), (4, 1, 4, 1),
                    (5, 0, 3, 0), (5, 0, 4, 1), (5, 1, 5, 2),
                    (1, 0, 4, 0);
                """
            )
            let database = try Database(root: store.root)
            var request = Message.FetchRequest(recipient: "example", limit: 2)
            var pages: [[Int64]] = []
            repeat {
                let page = try database.search(request)
                pages.append(page.records.map(\.id.rowID))
                #expect(page.indexedMessageCount == 5)
                request.cursor = page.nextCursor
            } while request.cursor != nil
            #expect(pages == [[5, 4], [3, 2], [1]])

            // A page that ends at a message with several matches has the right next cursor.
            let first = try database.search(.init(recipient: "example", limit: 3))
            #expect(first.records.map(\.id.rowID) == [5, 4, 3])
            #expect(first.nextCursor?.description == "V10:300.0:3")
        }

        @Test("A recipient filter needs the recipient table and its columns")
        func recipientFilterNeedsRecipientTable() throws {
            try store.execute("DROP TABLE recipients")
            let database = try Database(root: store.root)
            #expect(throws: MailError.unsupportedSchema) { try database.fetch(.init(recipient: "carol")) }
            #expect(throws: MailError.unsupportedSchema) { try database.search(.init(recipient: "carol")) }
            // Requests without the filter do not need the table.
            #expect(try database.fetch(.init()).map(\.id.rowID) == [3, 2, 1])

            try store.execute("CREATE TABLE recipients (ROWID INTEGER PRIMARY KEY, message INTEGER, address INTEGER)")
            #expect(throws: MailError.unsupportedSchema) { try database.fetch(.init(recipient: "carol")) }
        }

        @Test("Without display names, a recipient filter matches addresses only")
        func recipientFilterWithoutDisplayNames() throws {
            try store.execute("ALTER TABLE addresses DROP COLUMN comment")
            let database = try Database(root: store.root)
            #expect(try database.fetch(.init(recipient: "carol@")).map(\.id.rowID) == [3])
            #expect(try database.fetch(.init(recipient: "Carter")).isEmpty)
            #expect(try database.fetch(.init()).allSatisfy { $0.senderName == nil })
        }

        @Test("Messages report the sender's display name when the index has one")
        func senderDisplayName() throws {
            let database = try Database(root: store.root)
            let records = try database.fetch(.init())
            // Bob, the sender of message 3, has an empty name.
            #expect(records.map(\.senderName) == [nil, "Alice Archer", "Alice Archer"])
            #expect(records.map(\.sender) == ["bob@example.com", "alice@example.com", "alice@example.com"])
            try store.execute("UPDATE addresses SET comment = NULL WHERE ROWID = 1")
            #expect(try database.record(for: records[1].id).senderName == nil)
        }
    }
}
