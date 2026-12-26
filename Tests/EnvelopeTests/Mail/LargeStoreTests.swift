import Foundation
import Testing

@testable import Envelope

extension MailTests {
    /// Searches of a store with 600,000 messages, within the default time limit.
    @Suite
    struct LargeStoreTests {
        let store: MailStore

        /// Replaces the messages of the synthetic store and adds the indexes that Mail has.
        ///
        /// Messages 1 through 200 are the oldest, and their home is mailbox 3.
        /// The home of the other messages is mailbox 1 for odd rows and mailbox 2 for even rows.
        /// Mailbox 4 labels mailbox 1's 200 oldest messages, and mailbox 5 labels all 299,900 of them.
        /// Mailbox 6 is empty.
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
                WITH RECURSIVE counter(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM counter WHERE n < 600000)
                INSERT INTO messages
                    SELECT n, CASE WHEN n <= 200 THEN 3 WHEN n % 2 THEN 1 ELSE 2 END, 1, 1, n * 300, 0, 'id@example.com' FROM counter;
                INSERT INTO labels SELECT ROWID, 5 FROM messages WHERE mailbox = 1;
                INSERT INTO labels SELECT ROWID, 4 FROM messages WHERE mailbox = 1 AND ROWID <= 600;
                CREATE INDEX messages_date_received_index ON messages(date_received);
                CREATE INDEX messages_mailbox_date_received_index ON messages(mailbox, date_received);
                CREATE INDEX labels_mailbox_id_index ON labels(mailbox_id);
                """
            )
        }

        @Test("Mailbox counts of a large store finish within the time limit")
        func mailboxCountsFinish() throws {
            let database = try Database(root: store.root)
            // The date range keeps the page query fast, so only the count depends on the size of the store.
            let recent = Date(timeIntervalSince1970: 599_900 * 300)
            for (rowID, count) in [(3, 200), (4, 200), (6, 0), (1, 299_900)] as [(Int64, Int)] {
                let result = try database.search(.init(mailboxID: .v10(rowID), startDate: recent))
                #expect(result.indexedMessageCount == count, "Mailbox \(rowID)")
            }
            let scoped = Message.FetchRequest(mailboxID: .v10(4), homeMailboxIDs: [.v10(2)], startDate: recent)
            #expect(try database.search(scoped).indexedMessageCount == 0)
        }
    }
}
