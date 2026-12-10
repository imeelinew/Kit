import Foundation
import SQLite3
import Synchronization

struct ClipboardSearchCursor: Sendable, Equatable {
    let lastCopiedAt: Date
    let rowID: Int64
}

struct ClipboardSearchPage: Sendable {
    let items: [ClipboardItem]
    let nextCursor: ClipboardSearchCursor?
    /// A query that did not finish. Empty `items` with `failed == false` is a real zero-hit page.
    var failed = false
}

struct SearchMetadataUpdate: Sendable {
    let id: String
    let text: String
    var retryCount = 0
}

enum ClipboardSearch {
    /// Reusable read-only connections keyed by path + inode, with per-connection statement cache.
    private final class ReaderConnection: @unchecked Sendable {
        let db: OpaquePointer
        let inode: UInt64
        let device: Int32
        var statements: [String: OpaquePointer] = [:]

        init(db: OpaquePointer, inode: UInt64, device: Int32) {
            self.db = db
            self.inode = inode
            self.device = device
        }

        func statement(for sql: String) -> OpaquePointer? {
            if let cached = statements[sql] {
                ClipboardSQLite.reset(cached)
                return cached
            }
            guard let stmt = ClipboardSQLite.prepare(sql, in: db, operation: "prepare search") else {
                return nil
            }
            if statements.count >= 24 {
                for (_, old) in statements { sqlite3_finalize(old) }
                statements.removeAll(keepingCapacity: true)
            }
            statements[sql] = stmt
            return stmt
        }

        func close() {
            for (_, stmt) in statements { sqlite3_finalize(stmt) }
            statements.removeAll()
            sqlite3_close_v2(db)
        }
    }

    private final class ReaderPool: @unchecked Sendable {
        private let state = Mutex<[String: [ReaderConnection]]>([:])

        private static func fileIdentity(_ path: String) -> (inode: UInt64, device: Int32)? {
            var st = stat()
            guard stat(path, &st) == 0 else { return nil }
            return (st.st_ino, st.st_dev)
        }

        func checkout(path: String) -> ReaderConnection? {
            guard let identity = Self.fileIdentity(path) else { return nil }
            let pooled: ReaderConnection? = state.withLock { pool in
                guard var list = pool[path], !list.isEmpty else { return nil }
                while let candidate = list.popLast() {
                    if candidate.inode == identity.inode && candidate.device == identity.device {
                        pool[path] = list.isEmpty ? nil : list
                        return candidate
                    }
                    candidate.close()
                }
                pool[path] = nil
                return nil
            }
            if let pooled { return pooled }
            var db: OpaquePointer?
            guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
                ClipboardSQLite.logFailure(db, operation: "open search database")
                sqlite3_close_v2(db)
                return nil
            }
            sqlite3_busy_timeout(db, 500)
            return ReaderConnection(db: db, inode: identity.inode, device: identity.device)
        }

        func checkin(_ conn: ReaderConnection, path: String) {
            sqlite3_progress_handler(conn.db, 0, nil, nil)
            let drop = state.withLock { pool -> ReaderConnection? in
                var list = pool[path] ?? []
                if list.count >= 2 { return conn }
                if pool.count >= 8, pool[path] == nil, let evictKey = pool.keys.first {
                    pool.removeValue(forKey: evictKey)?.forEach { $0.close() }
                }
                list.append(conn)
                pool[path] = list
                return nil
            }
            drop?.close()
        }

        func close(path: String) {
            let removed = state.withLock { $0.removeValue(forKey: path) }
            removed?.forEach { $0.close() }
        }
    }

    private static let readerPool = ReaderPool()

    static func closeConnections(for path: String) {
        readerPool.close(path: path)
    }

    /// Combine indexed hits with a filtered resident snapshot while pinyin indexing catches up
    static func query(
        path: String, query: String, kind: ClipboardItem.Kind?,
        stackID: ClipboardStack.ID?, after cursor: ClipboardSearchCursor?, limit: Int,
        includesImageText: Bool, residentItems: [ClipboardItem],
        stackAddedAt: [ClipboardItem.ID: Date] = [:]
    ) -> ClipboardSearchPage? {
        guard let page = queryDatabase(
            path: path, query: query, kind: kind, stackID: stackID,
            after: cursor, limit: limit, includesImageText: includesImageText),
            !Task.isCancelled
        else { return nil }
        guard !residentItems.isEmpty else { return page }

        // Database hits are authoritative, only missing residents need literal or pinyin matching
        let databaseIDs = Set(page.items.map(\.id))
        var additions: [ClipboardItem] = []
        for item in residentItems {
            guard !Task.isCancelled else { return nil }
            if !databaseIDs.contains(item.id),
                item.matches(query, includeImageText: includesImageText)
            {
                additions.append(item)
            }
        }
        guard !Task.isCancelled else { return nil }
        guard !additions.isEmpty else { return page }
        let ordered: [ClipboardItem]
        if stackID != nil {
            ordered = displayOrder(page.items + additions, stackAddedAt: stackAddedAt)
        } else {
            ordered = displayOrder(page.items + additions)
        }
        return ClipboardSearchPage(items: ordered, nextCursor: page.nextCursor)
    }

    /// One canonical order for the normal list and every search path: newest copy first.
    /// Original offsets make exact timestamp ties stable.
    static func displayOrder(
        _ values: [ClipboardItem], stackAddedAt: [ClipboardItem.ID: Date] = [:]
    ) -> [ClipboardItem] {
        values.enumerated().sorted { lhs, rhs in
            let lTime = max(stackAddedAt[lhs.element.id] ?? lhs.element.lastCopiedAt, lhs.element.lastCopiedAt)
            let rTime = max(stackAddedAt[rhs.element.id] ?? rhs.element.lastCopiedAt, rhs.element.lastCopiedAt)
            if lTime != rTime {
                return lTime > rTime
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    static func queryDatabase(
        path: String, query: String, kind: ClipboardItem.Kind?,
        stackID: ClipboardStack.ID?, after cursor: ClipboardSearchCursor?, limit: Int,
        includesImageText: Bool = true
    ) -> ClipboardSearchPage? {
        guard !Task.isCancelled, let reader = readerPool.checkout(path: path) else { return nil }
        var keepConnection = true
        defer {
            if keepConnection { readerPool.checkin(reader, path: path) } else { reader.close() }
        }
        // Interrupt cancelled scans inside sqlite3_step, including no-result short queries.
        sqlite3_progress_handler(reader.db, 1000, { _ in Task.isCancelled ? 1 : 0 }, nil)

        let predicate = textPredicate(query: query, includesImageText: includesImageText)
        let sortExpr = stackID == nil
            ? "i.created_at"
            : "MAX(COALESCE(si.added_at, i.created_at), i.created_at)"
        let stackPredicate = stackID == nil
            ? " AND NOT EXISTS (SELECT 1 FROM stack_items si WHERE si.item_id = i.id)"
            : " AND si.stack_id = ?"
        let sql = """
            SELECT i.id, i.kind, i.text, i.image_path, i.created_at, i.source_app,
                   i.image_fingerprint, i.custom_title, i.first_copied_at,
                   i.ocr_text, i.ocr_status, i.ocr_version, i.ocr_attempts, i.copy_count,
                   i.rowid, \(sortExpr)
            FROM items i
            \(stackID == nil ? "" : "JOIN stack_items si ON si.item_id = i.id")
            WHERE \(predicate.sql)\(kind == nil ? "" : " AND i.kind = ?")\(stackPredicate)\(cursor == nil ? "" : " AND (\(sortExpr) < ? OR (\(sortExpr) = ? AND i.rowid < ?))")
            ORDER BY \(sortExpr) DESC, i.rowid DESC
            LIMIT ?
            """
        guard let statement = reader.statement(for: sql) else {
            keepConnection = false
            return nil
        }
        defer { ClipboardSQLite.reset(statement) }

        var parameter: Int32 = 1
        for value in predicate.bindings {
            ClipboardSQLite.bindText(value, to: statement, at: parameter)
            parameter += 1
        }
        if let kind {
            ClipboardSQLite.bindText(kind.rawValue, to: statement, at: parameter)
            parameter += 1
        }
        if let stackID {
            ClipboardSQLite.bindText(stackID.uuidString, to: statement, at: parameter)
            parameter += 1
        }
        if let cursor {
            let ts = cursor.lastCopiedAt.timeIntervalSince1970
            ClipboardSQLite.bindDouble(ts, to: statement, at: parameter)
            ClipboardSQLite.bindDouble(ts, to: statement, at: parameter + 1)
            ClipboardSQLite.bindInt64(cursor.rowID, to: statement, at: parameter + 2)
            parameter += 3
        }
        ClipboardSQLite.bindInt64(Int64(limit + 1), to: statement, at: parameter)

        var results: [(item: ClipboardItem, cursor: ClipboardSearchCursor)] = []
        var status = sqlite3_step(statement)
        while status == SQLITE_ROW {
            if Task.isCancelled { return nil }
            if let item = ClipboardSQLite.row(statement) {
                let sortTimestamp = Date(timeIntervalSince1970: sqlite3_column_double(statement, 15))
                results.append((
                    item: item,
                    cursor: ClipboardSearchCursor(
                        lastCopiedAt: sortTimestamp,
                        rowID: sqlite3_column_int64(statement, 14))))
                if results.count > limit { break }
            }
            status = sqlite3_step(statement)
        }
        guard status == SQLITE_DONE || (status == SQLITE_ROW && results.count > limit) else {
            if status != SQLITE_INTERRUPT {
                ClipboardSQLite.logFailure(reader.db, operation: "search step")
                keepConnection = false
            }
            return nil
        }
        let hasMore = results.count > limit
        if hasMore { results.removeLast() }
        return ClipboardSearchPage(
            items: results.map(\.item),
            nextCursor: hasMore ? results.last?.cursor : nil)
    }

    private static func textPredicate(
        query: String, includesImageText: Bool
    ) -> (sql: String, bindings: [String]) {
        guard !query.isEmpty else { return ("1 = 1", []) }

        let pattern = containsPattern(query)
        let usesFTS = query.count >= 3
        var contentCondition: String
        var bindings: [String] = []
        if usesFTS {
            contentCondition = "i.rowid IN (SELECT rowid FROM items_fts WHERE items_fts MATCH ?)"
            bindings.append(ftsPhrase(query))
        } else {
            contentCondition = """
                (i.text LIKE ? ESCAPE '\\' OR i.pinyin LIKE ? ESCAPE '\\'
                 OR i.pinyin_initials LIKE ? ESCAPE '\\')
                """
            bindings.append(contentsOf: [pattern, pattern, pattern])
        }
        // Support spaced/apostrophized Latin pinyin queries directly in SQLite
        if Pinyin.queryLooksLatin(query) {
            let compacted = Pinyin.compact(query)
            if !compacted.isEmpty, compacted != query.lowercased() {
                if compacted.count >= 3 {
                    contentCondition = "(\(contentCondition) OR i.rowid IN (SELECT rowid FROM items_fts WHERE items_fts MATCH ?))"
                    bindings.append(ftsPhrase(compacted))
                } else {
                    let compactPattern = containsPattern(compacted)
                    contentCondition = "(\(contentCondition) OR i.pinyin LIKE ? ESCAPE '\\' OR i.pinyin_initials LIKE ? ESCAPE '\\')"
                    bindings.append(contentsOf: [compactPattern, compactPattern])
                }
            }
        }
        // OCR pinyin also lives in the common text index, custom titles remain searchable
        if !includesImageText {
            contentCondition = "(i.kind != 'image' AND \(contentCondition))"
        }
        var conditions = [contentCondition]
        if includesImageText {
            let imageQuery = ClipboardImageTextRecognition.normalizedText(query)
            if usesFTS && imageQuery.count >= 3 {
                conditions.append("i.rowid IN (SELECT rowid FROM image_ocr_fts WHERE image_ocr_fts MATCH ?)")
                bindings.append(ftsPhrase(imageQuery))
            } else {
                conditions.append("i.ocr_text LIKE ? ESCAPE '\\'")
                bindings.append(containsPattern(imageQuery))
            }
        }
        conditions.append(
            "i.rowid IN (SELECT rowid FROM items WHERE custom_title IS NOT NULL AND custom_title LIKE ? ESCAPE '\\')")
        bindings.append(pattern)
        return ("(" + conditions.joined(separator: " OR ") + ")", bindings)
    }

    private static func containsPattern(_ text: String) -> String {
        let escaped = text
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        return "%\(escaped)%"
    }

    private static func ftsPhrase(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func updateMetadata(
        path: String, batch: [SearchMetadataUpdate],
        makeSearchForms: @Sendable (String) -> Pinyin.SearchForms = { Pinyin.searchForms(for: $0) }
    ) -> Bool {
        var connection: OpaquePointer?
        guard sqlite3_open_v2(path, &connection, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let connection
        else {
            sqlite3_close_v2(connection)
            return false
        }
        defer { sqlite3_close_v2(connection) }
        sqlite3_busy_timeout(connection, 1000)
        guard let update = ClipboardSQLite.prepare(
            "UPDATE items SET pinyin = ?, pinyin_initials = ? WHERE id = ?",
            in: connection, operation: "prepare metadata update"
        ) else { return false }
        defer { sqlite3_finalize(update) }
        // Compute without a write transaction, then autocommit each row independently
        // A failed or cancelled batch can be replayed because these updates are idempotent
        for entry in batch {
            guard !Task.isCancelled else { return false }
            let forms = makeSearchForms(entry.text)
            guard !Task.isCancelled else { return false }
            ClipboardSQLite.bindText(forms.full, to: update, at: 1)
            ClipboardSQLite.bindText(forms.initials, to: update, at: 2)
            ClipboardSQLite.bindText(entry.id, to: update, at: 3)
            guard ClipboardSQLite.stepAndReset(update) else { return false }
        }
        return !Task.isCancelled
    }
}
