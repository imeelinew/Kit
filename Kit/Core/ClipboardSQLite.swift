import Foundation
import OSLog
import SQLite3

private let clipboardDatabaseLogger = Logger(subsystem: "com.eli.Kit", category: "ClipboardDatabase")

let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

enum ClipboardSQLite {
    static func logFailure(_ db: OpaquePointer?, operation: String) {
        let detail = db.map { String(cString: sqlite3_errmsg($0)) } ?? "no database connection"
        clipboardDatabaseLogger.error("\(operation, privacy: .public) failed: \(detail, privacy: .public)")
    }

    static let imageBackedPredicate =
        "((kind = 'image' AND image_path IS NOT NULL) OR (kind = 'file' AND file_is_image = 1 AND file_urls IS NOT NULL))"

    static let itemSelection = """
        SELECT id, kind, text, image_path, created_at, source_app,
               image_fingerprint, custom_title, first_copied_at,
               ocr_text, ocr_status, ocr_version, ocr_attempts, copy_count, file_urls, file_is_image
        FROM items
        """

    static let itemSelectionWithRowID = """
        SELECT id, kind, text, image_path, created_at, source_app,
               image_fingerprint, custom_title, first_copied_at,
               ocr_text, ocr_status, ocr_version, ocr_attempts, copy_count, file_urls, file_is_image, rowid
        FROM items
        """

    static func transaction(in db: OpaquePointer?, _ body: () -> Bool) -> Bool {
        guard sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK else { return false }
        if body(), sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK { return true }
        sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
        return false
    }

    static func prepare(_ sql: String, in db: OpaquePointer?, operation: String = "prepare statement") -> OpaquePointer? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            logFailure(db, operation: operation)
            sqlite3_finalize(stmt)
            return nil
        }
        return stmt
    }

    @discardableResult
    static func execute(_ sql: String, in db: OpaquePointer?) -> Bool {
        sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    @discardableResult
    static func stepAndReset(_ stmt: OpaquePointer) -> Bool {
        let status = sqlite3_step(stmt)
        reset(stmt)
        return status == SQLITE_DONE
    }

    static func reset(_ stmt: OpaquePointer) {
        sqlite3_reset(stmt)
        sqlite3_clear_bindings(stmt)
    }

    static func prepareSchema(in db: OpaquePointer) -> Bool {
        Schema(database: db).prepare()
    }

    @discardableResult
    static func bindText(_ text: String?, to stmt: OpaquePointer, at index: Int32) -> Bool {
        sqlite3_bind_text(stmt, index, text, text.map { Int32($0.utf8.count) } ?? 0, SQLITE_TRANSIENT) == SQLITE_OK
    }

    static func bindInt(_ value: Int, to stmt: OpaquePointer, at index: Int32) {
        sqlite3_bind_int(stmt, index, Int32(value))
    }

    static func bindInt64(_ value: Int64, to stmt: OpaquePointer, at index: Int32) {
        sqlite3_bind_int64(stmt, index, value)
    }

    static func bindDouble(_ value: Double, to stmt: OpaquePointer, at index: Int32) {
        sqlite3_bind_double(stmt, index, value)
    }

    static func bindBlob(_ data: Data, to stmt: OpaquePointer, at index: Int32) {
        _ = data.withUnsafeBytes {
            sqlite3_bind_blob(stmt, index, $0.baseAddress, Int32($0.count), SQLITE_TRANSIENT)
        }
    }

    static func bindNull(to stmt: OpaquePointer, at index: Int32) {
        sqlite3_bind_null(stmt, index)
    }

    static func row(_ stmt: OpaquePointer?) -> ClipboardItem? {
        guard let stmt, let idString = columnString(stmt, 0),
            let id = UUID(uuidString: idString),
            let kindString = columnString(stmt, 1),
            let storedKind = ClipboardItem.Kind(rawValue: kindString)
        else { return nil }
        let imagePath = columnString(stmt, 3)
        guard let fileURLs = decodeFileURLs(
            columnString(stmt, 14), kind: storedKind, imagePath: imagePath)
        else { return nil }
        let imageOCR: ClipboardImageOCR?
        if let status = columnString(stmt, 10).flatMap(ClipboardImageOCR.Status.init(rawValue:)) {
            imageOCR = ClipboardImageOCR(
                text: columnString(stmt, 9), status: status,
                version: Int(sqlite3_column_int(stmt, 11)),
                attempts: Int(sqlite3_column_int(stmt, 12)))
        } else {
            imageOCR = nil
        }
        return ClipboardItem(
            id: id, kind: storedKind, text: columnString(stmt, 2), imagePath: imagePath,
            imageFingerprint: columnString(stmt, 6),
            fileURLs: fileURLs, fileIsImage: sqlite3_column_int(stmt, 15) != 0,
            lastCopiedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4)),
            sourceBundleID: columnString(stmt, 5), customTitle: columnString(stmt, 7),
            firstCopiedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 8)),
            copyCount: Int(sqlite3_column_int64(stmt, 13)),
            imageOCR: imageOCR)
    }

    static func encodedFileURLs(_ urls: [URL]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: urls.map(\.absoluteString)) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func decodeFileURLs(
        _ raw: String?, kind: ClipboardItem.Kind, imagePath: String?
    ) -> [URL]? {
        guard let raw else { return kind == .file ? nil : [] }
        guard let data = raw.data(using: .utf8),
            let values = (try? JSONSerialization.jsonObject(with: data)) as? [String]
        else { return nil }
        var urls: [URL] = []
        urls.reserveCapacity(values.count)
        for value in values {
            guard let url = URL(string: value), url.isFileURL else { return nil }
            urls.append(url.standardizedFileURL)
        }
        if kind == .file { return urls.isEmpty ? nil : urls }
        if kind == .image, imagePath == nil { return urls.count == 1 ? urls : nil }
        return urls.isEmpty ? urls : nil
    }

    static func columnString(_ stmt: OpaquePointer?, _ index: Int32) -> String? {
        guard let ptr = sqlite3_column_text(stmt, index) else { return nil }
        let count = Int(sqlite3_column_bytes(stmt, index))
        return String(decoding: UnsafeBufferPointer(start: ptr, count: count), as: UTF8.self)
    }
}

extension ClipboardSQLite {
    private struct Schema {
        let database: OpaquePointer

        private static var currentUserVersion: Int32 {
            Int32(310 + ClipboardImageTextRecognition.version)
        }

        func prepare() -> Bool {
            guard execute("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA busy_timeout=1000;")
            else { return false }
            if userVersion() == Self.currentUserVersion { return true }
            guard execute(Self.coreSchema), let tableInfo = itemsTableInfo() else { return false }
            let stackColumns = tableColumns("stacks")
            let hadItemsFTS = tableExists("items_fts")
            let hadImageOCRFTS = tableExists("image_ocr_fts")
            return ClipboardSQLite.transaction(in: database) {
                if !stackColumns.contains("color") {
                    guard execute("ALTER TABLE stacks ADD COLUMN color TEXT") else { return false }
                }
                let definitions = [
                    ("first_copied_at", "REAL"), ("copy_count", "INTEGER NOT NULL DEFAULT 1"),
                    ("file_urls", "TEXT"), ("file_bookmarks", "BLOB"), ("file_signature", "TEXT"),
                    ("file_is_image", "INTEGER NOT NULL DEFAULT 0"),
                    ("ocr_text", "TEXT"), ("ocr_status", "TEXT"), ("ocr_version", "INTEGER"),
                    ("ocr_attempts", "INTEGER NOT NULL DEFAULT 0"),
                ]
                for (name, type) in definitions where !tableInfo.columns.contains(name) {
                    guard execute("ALTER TABLE items ADD COLUMN \(name) \(type)") else { return false }
                }
                // Preserve copy history and searchable text while upgrading legacy rows
                guard execute("""
                    UPDATE items SET first_copied_at = created_at WHERE first_copied_at IS NULL;
                    UPDATE items SET file_is_image = 1, kind = 'file'
                    WHERE kind = 'image' AND file_urls IS NOT NULL AND image_path IS NULL;
                    UPDATE items SET ocr_status = NULL, ocr_version = NULL, ocr_attempts = 0
                    WHERE \(ClipboardSQLite.imageBackedPredicate)
                      AND ocr_version IS NOT NULL
                      AND ocr_version != \(ClipboardImageTextRecognition.version);
                    """)
                else { return false }

                let rebuiltItemsTable = !tableInfo.hasIntegerPrimaryKey
                if rebuiltItemsTable {
                    guard rebuildItemsWithIntegerPrimaryKey() else { return false }
                }

                guard execute(Self.coreIndexes),
                    execute(Self.fileURLsSchema),
                    execute(Self.searchSchema),
                    execute(Self.imageSearchSchema)
                else { return false }

                // External-content FTS5 requires a rebuild when installed on a pre-existing table
                if !hadItemsFTS || rebuiltItemsTable {
                    guard execute("INSERT INTO items_fts(items_fts) VALUES('rebuild');") else {
                        return false
                    }
                }
                if !hadImageOCRFTS || rebuiltItemsTable {
                    guard execute("""
                        DELETE FROM image_ocr_fts;
                        INSERT INTO image_ocr_fts(rowid, ocr_text)
                        SELECT rowid, ocr_text FROM items WHERE ocr_text IS NOT NULL;
                        """)
                    else { return false }
                }
                return execute("PRAGMA user_version = \(Self.currentUserVersion);")
            }
        }

        private func userVersion() -> Int32 {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(database, "PRAGMA user_version", -1, &stmt, nil) == SQLITE_OK,
                sqlite3_step(stmt) == SQLITE_ROW
            else { return 0 }
            return sqlite3_column_int(stmt, 0)
        }

        private struct TableInfo {
            let columns: Set<String>
            let hasIntegerPrimaryKey: Bool
        }

        private func itemsTableInfo() -> TableInfo? {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(database, "PRAGMA table_info(items)", -1, &statement, nil) == SQLITE_OK,
                let statement
            else { return nil }
            var columns = Set<String>()
            var pkColumns: [(type: String, pk: Int32)] = []
            var status = sqlite3_step(statement)
            while status == SQLITE_ROW {
                if let name = ClipboardSQLite.columnString(statement, 1) { columns.insert(name) }
                let pk = sqlite3_column_int(statement, 5)
                if pk > 0 {
                    let type = ClipboardSQLite.columnString(statement, 2)?.uppercased() ?? ""
                    pkColumns.append((type, pk))
                }
                status = sqlite3_step(statement)
            }
            guard status == SQLITE_DONE else { return nil }
            let hasIntegerPK = pkColumns.count == 1 && pkColumns[0].type == "INTEGER"
            return TableInfo(columns: columns, hasIntegerPrimaryKey: hasIntegerPK)
        }

        private func tableColumns(_ name: String) -> Set<String> {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(database, "PRAGMA table_info(\(name))", -1, &statement, nil) == SQLITE_OK,
                let statement
            else { return [] }
            var columns = Set<String>()
            while sqlite3_step(statement) == SQLITE_ROW {
                if let col = ClipboardSQLite.columnString(statement, 1) { columns.insert(col) }
            }
            return columns
        }

        private func tableExists(_ name: String) -> Bool {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(
                database,
                "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ? LIMIT 1",
                -1, &statement, nil
            ) == SQLITE_OK, let statement else { return false }
            ClipboardSQLite.bindText(name, to: statement, at: 1)
            return sqlite3_step(statement) == SQLITE_ROW
        }

        /// Add an explicit INTEGER PRIMARY KEY so VACUUM preserves rowids referenced by FTS5 tables.
        private func rebuildItemsWithIntegerPrimaryKey() -> Bool {
            execute("""
                DROP TRIGGER IF EXISTS items_ai;
                DROP TRIGGER IF EXISTS items_ad;
                DROP TRIGGER IF EXISTS items_au;
                DROP TRIGGER IF EXISTS image_ocr_ai;
                DROP TRIGGER IF EXISTS image_ocr_ad;
                DROP TRIGGER IF EXISTS image_ocr_au;
                DROP TABLE IF EXISTS items_migrated;
                CREATE TABLE items_migrated(
                  seq INTEGER PRIMARY KEY,
                  id TEXT NOT NULL UNIQUE,
                  kind TEXT NOT NULL,
                  text TEXT,
                  image_path TEXT,
                  created_at REAL NOT NULL,
                  source_app TEXT,
                  image_fingerprint TEXT,
                  custom_title TEXT,
                  first_copied_at REAL,
                  copy_count INTEGER NOT NULL DEFAULT 1,
                  pinyin TEXT,
                  pinyin_initials TEXT,
                  ocr_text TEXT,
                  ocr_status TEXT,
                  ocr_version INTEGER,
                  ocr_attempts INTEGER NOT NULL DEFAULT 0,
                  file_urls TEXT,
                  file_bookmarks BLOB,
                  file_signature TEXT,
                  file_is_image INTEGER NOT NULL DEFAULT 0
                );
                INSERT INTO items_migrated(
                  seq, id, kind, text, image_path, created_at, source_app, image_fingerprint,
                  custom_title, first_copied_at, copy_count, pinyin, pinyin_initials,
                  ocr_text, ocr_status, ocr_version, ocr_attempts,
                  file_urls, file_bookmarks, file_signature, file_is_image
                )
                SELECT
                  rowid, id, kind, text, image_path, created_at, source_app, image_fingerprint,
                  custom_title, first_copied_at, copy_count, pinyin, pinyin_initials,
                  ocr_text, ocr_status, ocr_version, ocr_attempts,
                  file_urls, file_bookmarks, file_signature, file_is_image
                FROM items;
                DROP TABLE items;
                ALTER TABLE items_migrated RENAME TO items;
                """)
        }

        private func execute(_ sql: String) -> Bool {
            let ok = sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK
            if !ok { ClipboardSQLite.logFailure(database, operation: "schema") }
            return ok
        }

        private static let coreSchema = """
            CREATE TABLE IF NOT EXISTS items(
              seq INTEGER PRIMARY KEY,
              id TEXT NOT NULL UNIQUE,
              kind TEXT NOT NULL,
              text TEXT,
              image_path TEXT,
              created_at REAL NOT NULL,
              source_app TEXT,
              image_fingerprint TEXT,
              custom_title TEXT,
              first_copied_at REAL,
              copy_count INTEGER NOT NULL DEFAULT 1,
              pinyin TEXT,
              pinyin_initials TEXT,
              ocr_text TEXT,
              ocr_status TEXT,
              ocr_version INTEGER,
              ocr_attempts INTEGER NOT NULL DEFAULT 0,
              file_urls TEXT,
              file_bookmarks BLOB,
              file_signature TEXT,
              file_is_image INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE IF NOT EXISTS stacks(
              id TEXT NOT NULL UNIQUE,
              name TEXT NOT NULL,
              position INTEGER NOT NULL,
              color TEXT
            );
            INSERT INTO stacks(id, name, position) VALUES('\(ClipboardStack.favoritesID.uuidString)', 'Favorites', -1)
              ON CONFLICT(id) DO NOTHING;
            CREATE TABLE IF NOT EXISTS stack_items(
              item_id TEXT NOT NULL UNIQUE,
              stack_id TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS stack_items_stack_id
              ON stack_items(stack_id, item_id);
            CREATE TABLE IF NOT EXISTS pending_blob_deletions(
              path TEXT NOT NULL PRIMARY KEY
            );
            """

        private static let coreIndexes = """
            CREATE INDEX IF NOT EXISTS items_created_at ON items(created_at);
            CREATE INDEX IF NOT EXISTS items_kind ON items(kind);
            DROP INDEX IF EXISTS items_text_content;
            CREATE INDEX IF NOT EXISTS items_custom_title
              ON items(custom_title) WHERE custom_title IS NOT NULL;
            CREATE UNIQUE INDEX IF NOT EXISTS items_image_fingerprint
              ON items(image_fingerprint) WHERE image_fingerprint IS NOT NULL;
            CREATE INDEX IF NOT EXISTS items_image_path
              ON items(image_path) WHERE image_path IS NOT NULL;
            """

        private static let fileURLsSchema = """
            CREATE INDEX IF NOT EXISTS items_text_source
              ON items(text, source_app)
              WHERE text IS NOT NULL AND kind != 'image' AND file_urls IS NULL;
            CREATE INDEX IF NOT EXISTS items_file_source
              ON items(file_urls, source_app) WHERE file_urls IS NOT NULL;
            DROP INDEX IF EXISTS items_owned_image;
            """

        private static let searchSchema = """
            CREATE VIRTUAL TABLE IF NOT EXISTS items_fts USING fts5(
              text, pinyin, pinyin_initials,
              content='items', content_rowid='rowid', tokenize='trigram'
            );
            CREATE TRIGGER IF NOT EXISTS items_ai AFTER INSERT ON items BEGIN
              INSERT INTO items_fts(rowid, text, pinyin, pinyin_initials)
              VALUES(new.rowid, new.text, new.pinyin, new.pinyin_initials);
            END;
            CREATE TRIGGER IF NOT EXISTS items_ad AFTER DELETE ON items BEGIN
              INSERT INTO items_fts(items_fts, rowid, text, pinyin, pinyin_initials)
              VALUES('delete', old.rowid, old.text, old.pinyin, old.pinyin_initials);
            END;
            CREATE TRIGGER IF NOT EXISTS items_au
            AFTER UPDATE OF text, pinyin, pinyin_initials ON items BEGIN
              INSERT INTO items_fts(items_fts, rowid, text, pinyin, pinyin_initials)
              VALUES('delete', old.rowid, old.text, old.pinyin, old.pinyin_initials);
              INSERT INTO items_fts(rowid, text, pinyin, pinyin_initials)
              VALUES(new.rowid, new.text, new.pinyin, new.pinyin_initials);
            END;
            """

        /// Separate OCR index preserves the existing text index during the one-time schema upgrade.
        private static let imageSearchSchema = """
            CREATE VIRTUAL TABLE IF NOT EXISTS image_ocr_fts USING fts5(
              ocr_text, tokenize='trigram'
            );
            CREATE TRIGGER IF NOT EXISTS image_ocr_ai AFTER INSERT ON items
            WHEN new.ocr_text IS NOT NULL BEGIN
              INSERT INTO image_ocr_fts(rowid, ocr_text) VALUES(new.rowid, new.ocr_text);
            END;
            CREATE TRIGGER IF NOT EXISTS image_ocr_ad AFTER DELETE ON items
            WHEN old.ocr_text IS NOT NULL BEGIN
              DELETE FROM image_ocr_fts WHERE rowid = old.rowid;
            END;
            CREATE TRIGGER IF NOT EXISTS image_ocr_au AFTER UPDATE OF ocr_text ON items BEGIN
              DELETE FROM image_ocr_fts WHERE rowid = old.rowid;
              INSERT INTO image_ocr_fts(rowid, ocr_text)
              SELECT new.rowid, new.ocr_text WHERE new.ocr_text IS NOT NULL;
            END;
            DROP INDEX IF EXISTS items_pending_image_ocr;
            CREATE INDEX IF NOT EXISTS items_pending_image_ocr_v2 ON items(created_at)
              WHERE \(ClipboardSQLite.imageBackedPredicate) AND
                (ocr_status IS NULL OR (ocr_status = 'failed' AND ocr_attempts < \(ClipboardImageTextRecognition.maxAttempts)));
            """
    }
}
