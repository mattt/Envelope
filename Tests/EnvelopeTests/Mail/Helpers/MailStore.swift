@testable import Envelope
import Foundation
import SQLite3

/// A synthetic Mail folder with one store, `V10`, and a writer connection to its index.
///
/// The index uses WAL journal mode and disables automatic checkpoints,
/// so that tests can observe readers that delay a checkpoint.
/// The store has two mailboxes, two subjects, two senders, three messages,
/// and one label that gives message 2 membership in mailbox 1.
/// Deinitialization closes the writer and removes the folder.
final class MailStore {
    let root: URL
    private(set) var writer: OpaquePointer?

    /// The store directory.
    var version: URL { root.appendingPathComponent("V10") }
    /// The `.mbox` folder of mailbox 1.
    var mailbox: URL { version.appendingPathComponent("account/Inbox.mbox") }
    /// The Envelope Index file.
    var index: URL { version.appendingPathComponent("MailData/Envelope Index") }

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(
            at: version.appendingPathComponent("MailData"),
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(at: mailbox, withIntermediateDirectories: true)
        guard sqlite3_open(index.path, &writer) == SQLITE_OK else {
            throw MailError.indexNotReadable
        }
        try execute(
            """
            PRAGMA journal_mode=WAL;
            PRAGMA wal_autocheckpoint=0;
            CREATE TABLE messages (ROWID INTEGER PRIMARY KEY, mailbox INTEGER, subject INTEGER, sender INTEGER, date_received INTEGER, read INTEGER, message_id TEXT);
            CREATE TABLE mailboxes (ROWID INTEGER PRIMARY KEY, url TEXT);
            CREATE TABLE subjects (ROWID INTEGER PRIMARY KEY, subject TEXT);
            CREATE TABLE addresses (ROWID INTEGER PRIMARY KEY, address TEXT);
            CREATE TABLE labels (message_id INTEGER, mailbox_id INTEGER);
            INSERT INTO subjects VALUES (1, 'Budget 100%'), (2, 'Other');
            INSERT INTO addresses VALUES (1, 'alice@example.com'), (2, 'bob@example.com');
            INSERT INTO mailboxes VALUES (1, '\(mailbox.absoluteString)'), (2, '\(version.appendingPathComponent("account/Other.mbox").absoluteString)');
            INSERT INTO messages VALUES (1,1,1,1,100,0,'one@example.com'), (2,2,1,1,200,1,'two@example.com'), (3,1,2,2,300,0,'three@example.com');
            INSERT INTO labels VALUES (2,1);
            """
        )
    }

    deinit {
        sqlite3_close(writer)
        try? FileManager.default.removeItem(at: root)
    }

    /// Runs SQL on the writer connection.
    func execute(_ sql: String) throws {
        guard sqlite3_exec(writer, sql, nil, nil, nil) == SQLITE_OK else {
            throw MailError.queryFailed(String(cString: sqlite3_errmsg(writer)))
        }
    }

    /// The account map file, which the store does not have until a test writes it.
    var accountsMap: URL { version.appendingPathComponent("MailData/Signatures/AccountsMap.plist") }

    /// Writes a property list to the account map file.
    func writeAccountsMap(_ plist: Any, format: PropertyListSerialization.PropertyListFormat = .binary) throws {
        try FileManager.default.createDirectory(
            at: accountsMap.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try PropertyListSerialization.data(fromPropertyList: plist, format: format, options: 0).write(to: accountsMap)
    }

    /// Closes the writer connection before the test replaces the index.
    func closeWriter() {
        sqlite3_close(writer)
        writer = nil
    }

    /// Runs a truncating WAL checkpoint and returns its SQLite result code.
    ///
    /// The result is `SQLITE_BUSY` while a reader holds a snapshot.
    func checkpoint() -> Int32 {
        sqlite3_wal_checkpoint_v2(writer, nil, SQLITE_CHECKPOINT_TRUNCATE, nil, nil)
    }

    /// Adds the optional index columns and tables that newer stores record.
    ///
    /// Existing rows keep `NULL` in the new columns.
    /// Tests set the values that each one reads.
    func addExtendedColumns() throws {
        try execute(
            """
            ALTER TABLE messages ADD COLUMN flagged INTEGER;
            ALTER TABLE messages ADD COLUMN flag_color INTEGER;
            ALTER TABLE messages ADD COLUMN flags INTEGER;
            ALTER TABLE messages ADD COLUMN is_urgent INTEGER;
            ALTER TABLE messages ADD COLUMN deleted INTEGER;
            ALTER TABLE messages ADD COLUMN conversation_id INTEGER;
            ALTER TABLE messages ADD COLUMN unsubscribe_type INTEGER;
            ALTER TABLE messages ADD COLUMN global_message_id INTEGER;
            CREATE TABLE message_global_data (
                ROWID INTEGER PRIMARY KEY, message_id_header TEXT, model_category INTEGER,
                model_subcategory INTEGER, category_is_temporary INTEGER,
                category_model_version INTEGER, model_high_impact INTEGER,
                generated_summary INTEGER, follow_up_start_date REAL, follow_up_end_date REAL
            );
            CREATE TABLE generated_summaries (ROWID INTEGER PRIMARY KEY, summary BLOB);
            """
        )
    }

    /// Returns the contents of an `.emlx` file for a MIME message, with a trailing property list.
    func emlx(_ mime: String) -> Data {
        let payload = Data(mime.utf8)
        return Data("\(payload.count)\n".utf8) + payload + Data("\n<plist>ignored trailer</plist>".utf8)
    }
}

extension MessageFileReader {
    /// Reads and parses a message file the way the README describes.
    func readContent(_ record: Message, version: URL, cancellation: Cancellation = .init()) throws -> Content {
        try read(record, version: version, cancellation: cancellation) {
            try Content(emlx: $0, expectedMessageID: record.messageID, checkCancellation: cancellation.check)
        }
    }
}

extension Mailbox.ID {
    /// Returns the identifier of a mailbox in the synthetic store, `V10`.
    static func v10(_ rowID: Int64) -> Self {
        Self(store: "V10", rowID: rowID)
    }
}
