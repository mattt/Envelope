import Foundation

/// A message in the local Mail index.
public struct Message: Sendable, Hashable, Identifiable {
    /// An identifier that finds a message again in the same store.
    ///
    /// The identifier includes the store and the home mailbox,
    /// so a lookup rejects an identifier from an earlier store or for a message that moved.
    /// Its string form is `store:mailboxID:rowID`, such as `V10:12:345`.
    public struct Identifier: Sendable, Hashable, LosslessStringConvertible {
        /// The name of the store directory, such as `V10`.
        public let store: String
        /// The row identifier of the home mailbox.
        public let mailboxID: Int64
        /// The row identifier of the message.
        public let rowID: Int64

        /// Creates an identifier from the values in an index row.
        init(store: String, mailboxID: Int64, rowID: Int64) {
            self.store = store
            self.mailboxID = mailboxID
            self.rowID = rowID
        }

        /// Creates an identifier from its string form, such as `V10:12:345`.
        ///
        /// The string must have three fields that colons separate:
        /// a store name that is not empty, a positive mailbox row identifier,
        /// and a positive message row identifier.
        /// The initializer returns `nil` if the string does not have this form.
        /// - Parameter description: The string form of an identifier.
        public init?(_ description: String) {
            let parts = description.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 3, !parts[0].isEmpty,
                let mailboxID = Int64(parts[1]), mailboxID > 0,
                let rowID = Int64(parts[2]), rowID > 0
            else { return nil }
            self.init(store: String(parts[0]), mailboxID: mailboxID, rowID: rowID)
        }

        /// The string form of the identifier, `store:mailboxID:rowID`.
        ///
        /// Pass this string to ``init(_:)`` to create the identifier again.
        public var description: String {
            "\(store):\(mailboxID):\(rowID)"
        }

        /// The identifier of the message's home mailbox in the same store.
        public var homeMailboxID: Mailbox.ID { Mailbox.ID(store: store, rowID: mailboxID) }
    }

    /// The identifier of the message, which includes its store and home mailbox.
    public let id: Identifier
    /// The URL string of the home mailbox, if Mail records one.
    public let mailboxURL: String?
    /// The subject in the index, if any.
    public let subject: String?
    /// The sender address in the index, if any.
    public let sender: String?
    /// The sender's display name in the index, if any.
    ///
    /// The value is `nil` when the index stores no name for the address,
    /// stores an empty name, or has no column for names.
    public let senderName: String?
    /// The date that Mail received the message.
    public let date: Date
    /// A Boolean value that indicates whether the index marks the message as read.
    public let isRead: Bool
    /// The value of the index's `message_id` column, if any.
    ///
    /// Some schemas store the RFC 5322 Message-ID in this column.
    /// Other schemas store an integer, which does not identify the message file.
    public let messageID: String?
    /// Whether the index marks the message as flagged, if the index records it.
    ///
    /// The value comes from the `flagged` column when the store has one,
    /// else from bit 4 of the `flags` column when the store has one.
    /// It is `nil` when the index records neither, or the value is `NULL`.
    public let isFlagged: Bool?
    /// The value of the index's `flag_color` column, if the index records one.
    ///
    /// Envelope reports the stored code without assigning it a color name;
    /// a code of 0 or `nil` does not name a color.
    public let flagColorCode: Int64?
    /// Whether the index marks the message as urgent, if the index records it.
    ///
    /// The value comes from the `is_urgent` column.
    /// It is `nil` when the index does not record it, or the value is `NULL`.
    public let isUrgent: Bool?
    /// Whether the index marks the message as deleted, if the index records it.
    ///
    /// The value comes from the `deleted` column.
    /// It is `nil` when the index does not record it, or the value is `NULL`.
    public let isDeleted: Bool?
    /// The value of the index's `conversation_id` column, if the index records one.
    ///
    /// Messages that share a conversation identifier belong to one thread.
    /// Mail defaults `conversation_id` to 0 for messages outside a thread, which reads as `nil`.
    public let conversationID: Int64?
    /// The value of the index's `unsubscribe_type` column, if the index records one.
    ///
    /// Envelope reports the stored code without decoding it.
    public let unsubscribeTypeCode: Int64?
    /// The value of the index's `global_message_id` column, if the index records one.
    public let globalMessageID: Int64?
    /// The RFC 5322 Message-ID that the index records for the message's global data, if any.
    ///
    /// The value comes from `message_global_data.message_id_header`,
    /// joined through ``globalMessageID``.
    /// It is `nil` when the index does not record it.
    public let messageIDHeader: String?
    /// The value of `message_global_data.model_category`, if the index records one.
    ///
    /// Envelope reports the stored code without assigning it a category name.
    /// Together with ``isUrgent``, it is the input that Mail's primary-reason
    /// decoration uses: a model category of 0 is the primary category,
    /// and an urgent message in another category is time-sensitive.
    public let modelCategory: Int64?
    /// The value of `message_global_data.model_subcategory`, if the index records one.
    public let modelSubcategory: Int64?
    /// Whether `message_global_data.category_is_temporary` marks the category temporary, if recorded.
    public let categoryIsTemporary: Bool?
    /// The value of `message_global_data.category_model_version`, if the index records one.
    public let categoryModelVersion: Int64?
    /// Whether `message_global_data.model_high_impact` marks the message high-impact, if recorded.
    public let modelHighImpact: Bool?
    /// The start of the follow-up window that Mail records for the message, if any.
    ///
    /// The value comes from `message_global_data.follow_up_start_date`.
    /// A stored date of 0 is no date, so it reads as `nil`.
    public let followUpStartDate: Date?
    /// The end of the follow-up window that Mail records for the message, if any.
    ///
    /// The value comes from `message_global_data.follow_up_end_date`.
    /// A stored date of 0 is no date, so it reads as `nil`.
    public let followUpEndDate: Date?
    /// The generated summary that Mail records for the message, if requested and present.
    ///
    /// The value is the raw blob from the `generated_summaries` table that
    /// `message_global_data.generated_summary` references.
    /// Envelope returns the bytes without decoding them.
    /// It is `nil` unless ``FetchRequest/includesGeneratedSummary`` is `true`
    /// and the index records a summary for the message.
    public let generatedSummary: Data?
    /// The value of the index's `date_received` column, in seconds since 1970.
    ///
    /// Cursors keep this value, so that they compare with the column exactly.
    let receivedTimestamp: Double

    /// Reads the current row of a statement from ``FetchRequest/statement(matchesLabels:hasAddressNames:usesHomeIndex:countOnly:schema:)``.
    ///
    /// Columns after `senderName` are the optional index columns that
    /// ``Database/Schema`` probes, in the order that the statement selects them.
    /// A column that the store lacks selects `NULL`, so its value reads as `nil`.
    init(_ row: Database.Row, store: String) throws {
        guard let rowID = row.integer(0), let mailboxID = row.integer(1),
            let date = row.double(5), date.isFinite
        else {
            throw MailError.unsupportedSchema
        }

        id = Identifier(store: store, mailboxID: mailboxID, rowID: rowID)
        mailboxURL = row.text(2)
        subject = row.text(3)
        sender = row.text(4)
        self.date = Date(timeIntervalSince1970: date)
        receivedTimestamp = date
        isRead = row.integer(6) == 1
        messageID = row.text(7)
        senderName = row.text(8).flatMap { $0.isEmpty ? nil : $0 }
        // The flagged column wins; the flags bitfield is the fallback for
        // stores that record the flag state only there.
        if let flagged = row.integer(9) {
            isFlagged = flagged != 0
        } else if let flags = row.integer(11) {
            isFlagged = flags & (1 << 4) != 0
        } else {
            isFlagged = nil
        }
        flagColorCode = row.integer(10)
        isUrgent = row.integer(12).map { $0 != 0 }
        isDeleted = row.integer(13).map { $0 != 0 }
        conversationID = row.integer(14).flatMap { $0 == 0 ? nil : $0 }
        unsubscribeTypeCode = row.integer(15)
        globalMessageID = row.integer(16)
        modelCategory = row.integer(17)
        modelSubcategory = row.integer(18)
        categoryIsTemporary = row.integer(19).map { $0 != 0 }
        categoryModelVersion = row.integer(20)
        modelHighImpact = row.integer(21).map { $0 != 0 }
        followUpStartDate = Self.followUpDate(row.double(22))
        followUpEndDate = Self.followUpDate(row.double(23))
        messageIDHeader = row.text(24)
        generatedSummary = row.blob(25)
    }

    /// Returns a follow-up date, where a stored 0 is no date.
    private static func followUpDate(_ timestamp: Double?) -> Date? {
        guard let timestamp, timestamp != 0, timestamp.isFinite else { return nil }
        return Date(timeIntervalSince1970: timestamp)
    }
}
