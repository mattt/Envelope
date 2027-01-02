import Foundation

extension Message {
    /// A metadata search of the local Mail index.
    ///
    /// Filters combine with AND.
    /// Results are ordered by received date and row identifier, newest first.
    /// They leave out messages for which the index has no received date.
    public struct FetchRequest: Sendable, Hashable {
        /// The number of results that a request returns when it does not set a limit.
        public static let defaultLimit = 30
        /// The largest limit that a request can set.
        public static let maximumLimit = 100

        /// A substring of the sender address to match without regard to case.
        public var sender: String?
        /// A substring of a To or Cc recipient's address or display name
        /// to match without regard to case.
        ///
        /// The filter does not match Bcc recipients.
        /// A message with several matching recipients appears once.
        /// The filter matches display names only when the index stores them.
        /// A store without a recipient table throws ``MailError/unsupportedSchema``.
        public var recipient: String?
        /// A substring of the subject to match without regard to case.
        public var subject: String?
        /// The identifier of a mailbox that holds the message or applies it as a label.
        public var mailboxID: Mailbox.ID?
        /// The mailboxes whose messages the search can return, or `nil` for all mailboxes.
        ///
        /// A message matches when its home mailbox is in the set.
        /// Unlike ``mailboxID``, the set does not match label membership.
        /// The filter is meant to keep a search within whole accounts,
        /// so the set usually holds every mailbox of each chosen account.
        /// A message whose home mailbox is outside the set does not match,
        /// even if a mailbox in the set applies it as a label.
        /// An empty set matches no messages.
        /// Identifiers that are not in the index match nothing and are not an error.
        /// An identifier from another store throws ``MailError/storeChanged``.
        public var homeMailboxIDs: Set<Mailbox.ID>?
        /// The earliest received date to include.
        public var startDate: Date?
        /// The received date at which the range ends.
        ///
        /// The range excludes messages that Mail received at this date.
        public var endDate: Date?
        /// The read state to match, or `nil` to match both states.
        public var isRead: Bool?
        /// The flagged state to match, or `nil` to match both states.
        ///
        /// Throws ``MailError/unsupportedSchema`` if the store records neither the
        /// `flagged` column nor the `flags` column.
        public var isFlagged: Bool?
        /// The flag color code to match, or `nil` to match any code.
        ///
        /// The code is the stored `flag_color` value, not a color name.
        /// Combine it with ``isFlagged`` set to `true` to match flagged messages of one color.
        /// Throws ``MailError/unsupportedSchema`` if the store does not record `flag_color`.
        public var flagColorCode: Int64?
        /// The urgent state to match, or `nil` to match both states.
        ///
        /// Throws ``MailError/unsupportedSchema`` if the store does not record `is_urgent`.
        public var isUrgent: Bool?
        /// The deleted state to match, or `nil` to match both states.
        ///
        /// Throws ``MailError/unsupportedSchema`` if the store does not record `deleted`.
        public var isDeleted: Bool?
        /// The conversation identifier to match, or `nil` to match any conversation.
        ///
        /// Throws ``MailError/unsupportedSchema`` if the store does not record `conversation_id`.
        public var conversationID: Int64?
        /// The model category code to match, or `nil` to match any category.
        ///
        /// The code is the stored `model_category` value, not a category name.
        /// Throws ``MailError/unsupportedSchema`` if the store does not record `model_category`.
        public var modelCategory: Int64?
        /// Whether Mail records a follow-up window for the message, or `nil` to match both.
        ///
        /// A follow-up window is a `follow_up_start_date` or `follow_up_end_date`
        /// that the index records and that is not 0.
        /// Throws ``MailError/unsupportedSchema`` if the store records neither column.
        public var hasFollowUp: Bool?
        /// Whether Mail records a generated summary for the message, or `nil` to match both.
        ///
        /// Throws ``MailError/unsupportedSchema`` if the store does not record `generated_summary`.
        public var hasGeneratedSummary: Bool?
        /// Whether to read each message's raw generated summary blob from `generated_summaries`.
        ///
        /// Defaults to `false`, so summaries are read only when a caller asks for them.
        public var includesGeneratedSummary: Bool
        /// The maximum number of results, from 1 through ``maximumLimit``.
        public var limit: Int
        /// The position after which results start, or `nil` for the first page.
        ///
        /// Use ``Store/SearchResult/nextCursor`` from the previous page.
        public var cursor: Cursor?
        /// The row identifier of one message to match.
        var rowID: Int64?
        /// The global message identifier to match.
        var globalMessageID: Int64?
        /// The RFC 5322 Message-ID header to match, with or without angle brackets.
        var messageIDHeader: String?

        /// Creates a search request.
        /// - Parameters:
        ///   - sender: A substring of the sender address to match without regard to case.
        ///   - recipient: A substring of a To or Cc recipient's address or display name
        ///     to match without regard to case.
        ///   - subject: A substring of the subject to match without regard to case.
        ///   - mailboxID: The identifier of a mailbox that holds the message or applies it as a label.
        ///   - homeMailboxIDs: The mailboxes whose messages the search can return, or `nil` for all mailboxes.
        ///   - startDate: The earliest received date to include.
        ///   - endDate: The received date at which the range ends.
        ///   - isRead: The read state to match, or `nil` to match both states.
        ///   - isFlagged: The flagged state to match, or `nil` to match both states.
        ///   - flagColorCode: The flag color code to match, or `nil` to match any code.
        ///   - isUrgent: The urgent state to match, or `nil` to match both states.
        ///   - isDeleted: The deleted state to match, or `nil` to match both states.
        ///   - conversationID: The conversation identifier to match, or `nil` to match any conversation.
        ///   - modelCategory: The model category code to match, or `nil` to match any category.
        ///   - hasFollowUp: Whether Mail records a follow-up window, or `nil` to match both.
        ///   - hasGeneratedSummary: Whether Mail records a generated summary, or `nil` to match both.
        ///   - includesGeneratedSummary: Whether to read each message's generated summary blob.
        ///   - limit: The maximum number of results, from 1 through ``maximumLimit``.
        ///   - cursor: The position after which results start, or `nil` for the first page.
        public init(
            sender: String? = nil,
            recipient: String? = nil,
            subject: String? = nil,
            mailboxID: Mailbox.ID? = nil,
            homeMailboxIDs: Set<Mailbox.ID>? = nil,
            startDate: Date? = nil,
            endDate: Date? = nil,
            isRead: Bool? = nil,
            isFlagged: Bool? = nil,
            flagColorCode: Int64? = nil,
            isUrgent: Bool? = nil,
            isDeleted: Bool? = nil,
            conversationID: Int64? = nil,
            modelCategory: Int64? = nil,
            hasFollowUp: Bool? = nil,
            hasGeneratedSummary: Bool? = nil,
            includesGeneratedSummary: Bool = false,
            limit: Int = FetchRequest.defaultLimit,
            cursor: Cursor? = nil
        ) {
            self.sender = sender
            self.recipient = recipient
            self.subject = subject
            self.mailboxID = mailboxID
            self.homeMailboxIDs = homeMailboxIDs
            self.startDate = startDate
            self.endDate = endDate
            self.isRead = isRead
            self.isFlagged = isFlagged
            self.flagColorCode = flagColorCode
            self.isUrgent = isUrgent
            self.isDeleted = isDeleted
            self.conversationID = conversationID
            self.modelCategory = modelCategory
            self.hasFollowUp = hasFollowUp
            self.hasGeneratedSummary = hasGeneratedSummary
            self.includesGeneratedSummary = includesGeneratedSummary
            self.limit = limit
            self.cursor = cursor
        }

        /// Creates a request for the message with a row identifier.
        init(rowID: Int64) {
            self.init()
            self.rowID = rowID
        }

        /// Checks the limit and the date range.
        /// - Throws: A ``ValidationError`` that describes the first invalid value.
        func validate() throws {
            guard (1 ... Self.maximumLimit).contains(limit) else {
                throw ValidationError.limitOutOfRange
            }
            if let startDate, let endDate, startDate >= endDate {
                throw ValidationError.invalidDateRange
            }
        }

        /// Returns a condition that finds a term in a column without regard to case.
        ///
        /// An ASCII term uses SQLite's `lower()`, which is faster than the registered function.
        /// `instr`, unlike `LIKE`, has no wildcard characters to escape.
        static func contains(_ column: String, _ term: String) -> String {
            if term.allSatisfy(\.isASCII) {
                return "instr(lower(\(column)), lower(?)) > 0"
            }
            return "\(containsFunction)(\(column), ?)"
        }

        /// The values of the index's `recipients.type` column that the recipient filter matches.
        ///
        /// Mail stores To recipients as 0 and Cc recipients as 1.
        /// The filter matches no other value, so it would leave out Bcc recipients if the index recorded them.
        static let matchedRecipientTypes: [Int64] = [0, 1]

        /// Returns the SQL that counts the messages of a mailbox filter's scope, and its bound values.
        ///
        /// The statement counts home messages and label messages separately,
        /// so that each count reads an index of the mailbox and not every message.
        /// It is slow for a mailbox with many labels.
        /// The second count leaves out home messages, so a message counts once.
        /// - Parameter mailboxID: The mailbox that holds the messages or applies them as a label.
        static func labeledCountStatement(mailboxID: Mailbox.ID, homeMailboxIDs: Set<Mailbox.ID>?) -> (
            sql: String, bindings: [Database.Binding]
        ) {
            var scope = ""
            var scopeBindings: [Database.Binding] = []
            if let homeMailboxIDs {
                let condition = homeCondition(homeMailboxIDs)
                scope = " AND " + condition.sql
                scopeBindings = condition.bindings
            }
            let mailbox = Database.Binding.integer(mailboxID.rowID)
            // CROSS JOIN makes SQLite read the labels first, even without index statistics.
            let sql = """
                SELECT
                (SELECT COUNT(*) FROM messages m
                JOIN mailboxes b ON b.ROWID = m.mailbox
                WHERE m.mailbox = ?\(scope))
                +
                (SELECT COUNT(*) FROM (SELECT DISTINCT message_id FROM labels WHERE mailbox_id = ?) l
                CROSS JOIN messages m ON m.ROWID = l.message_id
                JOIN mailboxes b ON b.ROWID = m.mailbox
                WHERE m.mailbox <> ?\(scope))
                """
            return (sql, [mailbox] + scopeBindings + [mailbox, mailbox] + scopeBindings)
        }

        /// Returns a condition that finds messages at home in a set of mailboxes, and its bound values.
        private static func homeCondition(_ homeMailboxIDs: Set<Mailbox.ID>) -> (sql: String, bindings: [Database.Binding]) {
            guard !homeMailboxIDs.isEmpty else { return ("0", []) }
            let rowIDs = homeMailboxIDs.map(\.rowID).sorted()
            let placeholders = Array(repeating: "?", count: rowIDs.count).joined(separator: ", ")
            return ("m.mailbox IN (\(placeholders))", rowIDs.map { .integer($0) })
        }

        /// Returns the SQL for the request and its bound values, in placeholder order.
        ///
        /// Throws ``MailError/unsupportedSchema`` if a filter needs a column or table
        /// that the store's index does not record.
        /// - Parameters:
        ///   - matchesLabels: Whether the mailbox filter also matches label membership.
        ///   - hasAddressNames: Whether the `addresses` table has a `comment` column with display names.
        ///   - usesHomeIndex: Whether a page can start from the messages of ``homeMailboxIDs`` in an index.
        ///     Otherwise, it reads messages by date. The result is the same.
        ///   - countOnly: Whether the statement counts the matches without pagination.
        ///   - schema: The optional columns that the store's index records.
        func statement(
            matchesLabels: Bool,
            hasAddressNames: Bool = false,
            usesHomeIndex: Bool = false,
            countOnly: Bool = false,
            schema: Database.Schema = .init(columns: [:])
        ) throws -> (sql: String, bindings: [Database.Binding]) {
            var (whereClause, bindings) = try filters(
                matchesLabels: matchesLabels,
                hasAddressNames: hasAddressNames,
                usesHomeIndex: usesHomeIndex,
                countOnly: countOnly,
                schema: schema
            )
            if !countOnly {
                bindings.append(pageLimit)
            }
            // Both pages and counts exclude messages whose home mailbox is missing.
            let joins = Self.joins(
                includeGlobalData: !countOnly || filtersGlobalData,
                includeGeneratedSummary: !countOnly && includesGeneratedSummary,
                includeSubject: !countOnly || subject != nil,
                includeSender: !countOnly || sender != nil,
                schema: schema
            )
            // The plus sign keeps SQLite from reading messages by date instead of from the home mailboxes.
            let order = countOnly ? "" : usesHomeIndex ? Self.sortedPageOrder : Self.pageOrder
            let columns =
                countOnly
                ? "COUNT(*)"
                : Self.pageColumns(
                    hasAddressNames: hasAddressNames,
                    includesGeneratedSummary: includesGeneratedSummary,
                    schema: schema
                )
            let sql = """
                SELECT \(columns)
                FROM messages m
                \(joins.joined(separator: "\n"))
                \(whereClause)
                \(order)
                """
            return (sql, bindings)
        }

        /// Returns the SQL for a page that finds home messages and label messages separately, and its bound values.
        ///
        /// The statement returns the same rows as ``statement(matchesLabels:hasAddressNames:usesHomeIndex:countOnly:schema:)``
        /// with label matching.
        /// That statement tests messages from the newest to the oldest until the page is full,
        /// so it reads most of the store when the mailbox is small or old.
        /// This statement finds the newest home messages and the newest label messages separately.
        /// It reads every label of the mailbox, and every home message if few of them match,
        /// so it is slow for a large mailbox.
        /// - Parameters:
        ///   - mailboxID: The mailbox that holds the messages or applies them as a label.
        ///   - hasAddressNames: Whether the `addresses` table has a `comment` column with display names.
        ///   - schema: The optional columns that the store's index records.
        func separatePageStatement(
            mailboxID: Mailbox.ID,
            hasAddressNames: Bool = false,
            schema: Database.Schema = .init(columns: [:])
        ) throws -> (
            sql: String, bindings: [Database.Binding]
        ) {
            var homeRequest = self
            homeRequest.mailboxID = mailboxID
            let home = try homeRequest.filters(
                matchesLabels: false,
                hasAddressNames: hasAddressNames,
                schema: schema
            )
            // The labels subquery replaces the mailbox filter.
            var labelRequest = self
            labelRequest.mailboxID = nil
            let label = try labelRequest.filters(
                matchesLabels: false,
                hasAddressNames: hasAddressNames,
                schema: schema
            )

            let innerJoins = Self.joins(
                includeGlobalData: filtersGlobalData,
                includeGeneratedSummary: false,
                includeSubject: true,
                includeSender: true,
                schema: schema
            ).joined(separator: "\n")
            let outerJoins = Self.joins(
                includeGlobalData: true,
                includeGeneratedSummary: includesGeneratedSummary,
                includeSubject: true,
                includeSender: true,
                schema: schema
            ).joined(separator: "\n")
            // UNION keeps one row for a message that is in both parts.
            // CROSS JOIN makes SQLite read the labels, and then the page, first,
            // even without index statistics.
            let columns = Self.pageColumns(
                hasAddressNames: hasAddressNames,
                includesGeneratedSummary: includesGeneratedSummary,
                schema: schema
            )
            let sql = """
                SELECT \(columns)
                FROM (
                SELECT * FROM (SELECT m.ROWID AS id FROM messages m
                \(innerJoins)
                \(home.whereClause)
                \(Self.pageOrder))
                UNION
                SELECT * FROM (SELECT m.ROWID AS id
                FROM (SELECT DISTINCT message_id FROM labels WHERE mailbox_id = ?) l
                CROSS JOIN messages m ON m.ROWID = l.message_id
                \(innerJoins)
                \(label.whereClause)
                \(Self.pageOrder))
                ) p
                CROSS JOIN messages m ON m.ROWID = p.id
                \(outerJoins)
                \(Self.pageOrder)
                """
            let bindings =
                home.bindings + [pageLimit]
                + [.integer(mailboxID.rowID)] + label.bindings + [pageLimit]
                + [pageLimit]
            return (sql, bindings)
        }

        private var filtersGlobalData: Bool {
            modelCategory != nil || hasFollowUp != nil || hasGeneratedSummary != nil || messageIDHeader != nil
        }

        private static func joins(
            includeGlobalData: Bool,
            includeGeneratedSummary: Bool,
            includeSubject: Bool,
            includeSender: Bool,
            schema: Database.Schema
        ) -> [String] {
            var joins = ["JOIN mailboxes b ON b.ROWID = m.mailbox"]
            if includeSubject {
                joins.append("LEFT JOIN subjects s ON s.ROWID = m.subject")
            }
            if includeSender {
                joins.append("LEFT JOIN addresses a ON a.ROWID = m.sender")
            }
            let hasGlobalData = schema.hasColumn("messages", "global_message_id")
            if includeGlobalData, hasGlobalData, schema.hasTable("message_global_data") {
                joins.append("LEFT JOIN message_global_data mgd ON mgd.ROWID = m.global_message_id")
                if includeGeneratedSummary,
                    schema.hasColumn("message_global_data", "generated_summary"),
                    schema.hasColumn("generated_summaries", "summary")
                {
                    joins.append("LEFT JOIN generated_summaries gs ON gs.ROWID = mgd.generated_summary")
                }
            }
            return joins
        }

        /// The columns that ``Message`` reads from a page statement.
        ///
        /// Optional columns select `NULL` when the store lacks them, or when the caller did not
        /// ask for generated summaries, so ``Message`` reads the same column positions for every store.
        private static func pageColumns(
            hasAddressNames: Bool,
            includesGeneratedSummary: Bool,
            schema: Database.Schema
        ) -> String {
            func hasColumn(_ table: String, _ column: String) -> Bool {
                schema.hasColumn(table, column)
            }
            func selected(_ expression: String, when present: Bool) -> String {
                present ? expression : "NULL"
            }
            let hasGlobalData = hasColumn("messages", "global_message_id")
            func globalColumn(_ column: String) -> String {
                selected("mgd.\(column)", when: hasGlobalData && hasColumn("message_global_data", column))
            }
            return [
                "m.ROWID", "m.mailbox", "b.url", "s.subject", "a.address", "m.date_received", "m.read",
                "m.message_id",
                selected("a.comment", when: hasAddressNames),
                selected("m.flagged", when: hasColumn("messages", "flagged")),
                selected("m.flag_color", when: hasColumn("messages", "flag_color")),
                selected("m.flags", when: hasColumn("messages", "flags")),
                selected("m.is_urgent", when: hasColumn("messages", "is_urgent")),
                selected("m.deleted", when: hasColumn("messages", "deleted")),
                selected("m.conversation_id", when: hasColumn("messages", "conversation_id")),
                selected("m.unsubscribe_type", when: hasColumn("messages", "unsubscribe_type")),
                selected("m.global_message_id", when: hasGlobalData),
                globalColumn("model_category"),
                globalColumn("model_subcategory"),
                globalColumn("category_is_temporary"),
                globalColumn("category_model_version"),
                globalColumn("model_high_impact"),
                globalColumn("follow_up_start_date"),
                globalColumn("follow_up_end_date"),
                globalColumn("message_id_header"),
                selected(
                    "gs.summary",
                    when: includesGeneratedSummary
                        && hasGlobalData
                        && hasColumn("message_global_data", "generated_summary")
                        && hasColumn("generated_summaries", "summary")
                ),
            ].joined(separator: ", ")
        }

        /// The order and limit of a page statement.
        private static let pageOrder = "ORDER BY m.date_received DESC, m.ROWID DESC LIMIT ?"
        /// The same order and limit, for a statement that must not read an index in that order.
        private static let sortedPageOrder = "ORDER BY +m.date_received DESC, m.ROWID DESC LIMIT ?"

        /// The bound value for the limit of a page statement.
        ///
        /// One extra row shows whether another page follows.
        private var pageLimit: Database.Binding {
            .integer(Int64(limit) + 1)
        }

        /// Returns a `WHERE` clause for the filters and the cursor, and its bound values, in placeholder order.
        ///
        /// The clause is empty if the request has no filters.
        private func filters(
            matchesLabels: Bool,
            hasAddressNames: Bool,
            usesHomeIndex: Bool = false,
            countOnly: Bool = false,
            schema: Database.Schema = .init(columns: [:])
        ) throws -> (
            whereClause: String, bindings: [Database.Binding]
        ) {
            var conditions: [String] = []
            var bindings: [Database.Binding] = []

            func hasColumn(_ table: String, _ column: String) -> Bool {
                schema.hasColumn(table, column)
            }
            let hasGlobalData = hasColumn("messages", "global_message_id")

            if let sender {
                conditions.append(Self.contains("a.address", sender))
                bindings.append(.text(sender))
            }
            if let recipient {
                // EXISTS matches each message once, however many of its recipients match.
                var matches = [Self.contains("ra.address", recipient)]
                bindings.append(.text(recipient))
                if hasAddressNames {
                    matches.append(Self.contains("ra.comment", recipient))
                    bindings.append(.text(recipient))
                }
                let types = Self.matchedRecipientTypes.map(String.init).joined(separator: ", ")
                conditions.append(
                    """
                    EXISTS (SELECT 1 FROM recipients r JOIN addresses ra ON ra.ROWID = r.address \
                    WHERE r.message = m.ROWID AND r.type IN (\(types)) \
                    AND (\(matches.joined(separator: " OR "))))
                    """
                )
            }
            if let subject {
                conditions.append(Self.contains("s.subject", subject))
                bindings.append(.text(subject))
            }
            if let mailboxID {
                if matchesLabels {
                    conditions.append(
                        """
                        (m.mailbox = ? OR EXISTS \
                        (SELECT 1 FROM labels l WHERE l.message_id = m.ROWID AND l.mailbox_id = ?))
                        """
                    )
                    bindings += [.integer(mailboxID.rowID), .integer(mailboxID.rowID)]
                } else {
                    conditions.append("m.mailbox = ?")
                    bindings.append(.integer(mailboxID.rowID))
                }
            }
            if let homeMailboxIDs {
                let condition = Self.homeCondition(homeMailboxIDs)
                // The plus sign keeps SQLite from collecting every message of whole accounts
                // through an index before it sorts them. A count has no order, so the index is best.
                conditions.append(usesHomeIndex || countOnly || homeMailboxIDs.isEmpty ? condition.sql : "+" + condition.sql)
                bindings += condition.bindings
            }
            if let startDate {
                conditions.append("m.date_received >= ?")
                bindings.append(.double(startDate.timeIntervalSince1970))
            }
            if let endDate {
                conditions.append("m.date_received < ?")
                bindings.append(.double(endDate.timeIntervalSince1970))
            }
            if let isRead {
                conditions.append("m.read = ?")
                bindings.append(.integer(isRead ? 1 : 0))
            }
            if let rowID {
                conditions.append("m.ROWID = ?")
                bindings.append(.integer(rowID))
            }
            if let globalMessageID {
                guard hasGlobalData else { throw MailError.unsupportedSchema }
                conditions.append("m.global_message_id = ?")
                bindings.append(.integer(globalMessageID))
            }
            if let messageIDHeader {
                guard hasGlobalData, hasColumn("message_global_data", "message_id_header") else {
                    throw MailError.unsupportedSchema
                }
                // Mail records a header with or without angle brackets.
                let trimmed =
                    messageIDHeader.hasPrefix("<") && messageIDHeader.hasSuffix(">")
                    ? String(messageIDHeader.dropFirst().dropLast()) : messageIDHeader
                let bracketed = "<\(trimmed)>"
                conditions.append("mgd.message_id_header IN (?, ?)")
                bindings += [.text(trimmed), .text(bracketed)]
            }
            if let isFlagged {
                if hasColumn("messages", "flagged") {
                    // The plus sign keeps SQLite from collecting every unflagged message through
                    // a flagged index before sorting by date. Flagged messages are few, and a count has no order.
                    conditions.append(isFlagged || countOnly ? "m.flagged = ?" : "+m.flagged = ?")
                    bindings.append(.integer(isFlagged ? 1 : 0))
                } else if hasColumn("messages", "flags") {
                    // Bit 4 of the flags bitfield is the flagged state.
                    conditions.append(isFlagged ? "(COALESCE(m.flags, 0) & 16) != 0" : "(COALESCE(m.flags, 0) & 16) = 0")
                } else {
                    throw MailError.unsupportedSchema
                }
            }
            if let flagColorCode {
                guard hasColumn("messages", "flag_color") else { throw MailError.unsupportedSchema }
                conditions.append("m.flag_color = ?")
                bindings.append(.integer(flagColorCode))
            }
            if let isUrgent {
                guard hasColumn("messages", "is_urgent") else { throw MailError.unsupportedSchema }
                conditions.append("m.is_urgent = ?")
                bindings.append(.integer(isUrgent ? 1 : 0))
            }
            if let isDeleted {
                guard hasColumn("messages", "deleted") else { throw MailError.unsupportedSchema }
                conditions.append("COALESCE(m.deleted, 0) = ?")
                bindings.append(.integer(isDeleted ? 1 : 0))
            }
            if let conversationID {
                guard hasColumn("messages", "conversation_id") else { throw MailError.unsupportedSchema }
                if conversationID == 0 {
                    // Mail defaults conversation_id to 0 for messages outside a thread, which read as nil.
                    conditions.append("0")
                } else {
                    conditions.append("m.conversation_id = ?")
                    bindings.append(.integer(conversationID))
                }
            }
            if let modelCategory {
                guard hasGlobalData, hasColumn("message_global_data", "model_category") else {
                    throw MailError.unsupportedSchema
                }
                conditions.append("mgd.model_category = ?")
                bindings.append(.integer(modelCategory))
            }
            if let hasFollowUp {
                let columns = ["follow_up_start_date", "follow_up_end_date"].filter {
                    hasGlobalData && hasColumn("message_global_data", $0)
                }
                guard !columns.isEmpty else { throw MailError.unsupportedSchema }
                if hasFollowUp {
                    conditions.append(
                        "(" + columns.map { "(mgd.\($0) IS NOT NULL AND mgd.\($0) != 0)" }.joined(separator: " OR ")
                            + ")"
                    )
                } else {
                    conditions.append(
                        "(" + columns.map { "(mgd.\($0) IS NULL OR mgd.\($0) = 0)" }.joined(separator: " AND ") + ")"
                    )
                }
            }
            if let hasGeneratedSummary {
                guard hasGlobalData, hasColumn("message_global_data", "generated_summary") else {
                    throw MailError.unsupportedSchema
                }
                conditions.append(
                    hasGeneratedSummary ? "mgd.generated_summary IS NOT NULL" : "mgd.generated_summary IS NULL"
                )
            }
            if let cursor, !countOnly {
                // Results are newest first, so the next page starts below the cursor.
                // The upper bound lets SQLite start at the cursor's date in an index.
                conditions.append("m.date_received <= ? AND (m.date_received < ? OR m.ROWID < ?)")
                bindings += [.double(cursor.receivedTimestamp), .double(cursor.receivedTimestamp), .integer(cursor.rowID)]
            }
            let whereClause =
                conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND ")
            return (whereClause, bindings)
        }
    }
}

extension Message.FetchRequest {
    /// A position in search results, after which the next page starts.
    ///
    /// A cursor names the last message of a page by its received date and row identifier,
    /// so messages that arrive between requests do not shift later pages, as an offset would.
    /// The string form round-trips through ``init(_:)``; treat it as opaque.
    public struct Cursor: Sendable, Hashable, LosslessStringConvertible {
        /// The name of the store directory, such as `V10`.
        let store: String
        /// The value of the index's `date_received` column for the message.
        let receivedTimestamp: Double
        /// The row identifier of the message.
        let rowID: Int64

        /// Creates a cursor that starts the next page after a message.
        /// - Parameter message: The last message of a page.
        public init(after message: Message) {
            store = message.id.store
            receivedTimestamp = message.receivedTimestamp
            rowID = message.id.rowID
        }

        /// Creates a cursor from its string form.
        ///
        /// The initializer returns `nil` if the string is not the form that ``description`` returns.
        /// - Parameter description: The string form of a cursor.
        public init?(_ description: String) {
            let parts = description.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 3, !parts[0].isEmpty,
                let receivedTimestamp = Double(parts[1]), receivedTimestamp.isFinite,
                let rowID = Int64(parts[2]), rowID > 0
            else { return nil }
            store = String(parts[0])
            self.receivedTimestamp = receivedTimestamp
            self.rowID = rowID
        }

        /// The string form of the cursor, such as `V10:1704067200.0:345`.
        public var description: String {
            "\(store):\(receivedTimestamp):\(rowID)"
        }
    }
}
