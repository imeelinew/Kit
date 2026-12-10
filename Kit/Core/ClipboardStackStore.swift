import Foundation
import SQLite3

extension ClipboardStore {
    func stackID(for itemID: ClipboardItem.ID) -> ClipboardStack.ID? {
        stackMembership[itemID]
    }

    func stack(for itemID: ClipboardItem.ID) -> ClipboardStack? {
        guard let stackID = stackMembership[itemID] else { return nil }
        return stacks.first { $0.id == stackID }
    }

    /// Moves an item into `stackID`, leaving any stack it was in before, and records `added_at`
    /// so freshly added items immediately surface first inside that stack without disturbing
    /// chronological Clipboard history.
    @discardableResult
    func assign(
        _ itemID: ClipboardItem.ID, to stackID: ClipboardStack.ID, at date: Date = Date()
    ) -> Bool {
        guard stacks.contains(where: { $0.id == stackID }) else { return false }
        guard stackMembership[itemID] != stackID else { return false }
        guard writeMembership(itemID, stackID: stackID, addedAt: date) else { return false }
        stackMembership[itemID] = stackID
        stackAddedAt[itemID] = date
        recordStackAddition(to: stackID)
        bumpStackMembershipVersion()
        revision &+= 1
        return true
    }

    func removeFromStack(_ itemID: ClipboardItem.ID) -> Bool {
        guard stackMembership[itemID] != nil else { return true }
        guard deleteMembership(itemID) else { return false }
        stackMembership.removeValue(forKey: itemID)
        stackAddedAt.removeValue(forKey: itemID)
        recordStackAddition(to: nil)
        bumpStackMembershipVersion()
        revision &+= 1
        return true
    }

    func createStack(name: String, color: ClipboardStackColor? = nil) -> ClipboardStack? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let stmt = insertStackStmt else { return nil }
        let chosenColor = color ?? nextStackColor()
        let stack = ClipboardStack(id: UUID(), name: trimmed, color: chosenColor)
        ClipboardSQLite.bindText(stack.id.uuidString, to: stmt, at: 1)
        ClipboardSQLite.bindText(trimmed, to: stmt, at: 2)
        ClipboardSQLite.bindInt64(Int64(stacks.count), to: stmt, at: 3)
        ClipboardSQLite.bindText(chosenColor.rawValue, to: stmt, at: 4)
        guard stepAndReset(stmt) else { return nil }
        stacks.append(stack)
        revision &+= 1
        return stack
    }

    func nextStackColor() -> ClipboardStackColor {
        let used = Set(stacks.filter { !$0.isFavorites }.map(\.color))
        let preferred: [ClipboardStackColor] = [.coral, .blue, .green, .orange, .purple, .teal, .pink, .indigo]
        if let unused = preferred.first(where: { !used.contains($0) }) { return unused }
        return ClipboardStackColor.defaultColor(for: stacks.count)
    }

    @discardableResult
    func setStackColor(_ id: ClipboardStack.ID, color: ClipboardStackColor) -> Bool {
        guard let index = stacks.firstIndex(where: { $0.id == id }) else { return false }
        if stacks[index].color == color { return true }
        guard let stmt = prepare("UPDATE stacks SET color = ? WHERE id = ?") else { return false }
        defer { sqlite3_finalize(stmt) }
        ClipboardSQLite.bindText(color.rawValue, to: stmt, at: 1)
        ClipboardSQLite.bindText(id.uuidString, to: stmt, at: 2)
        guard sqlite3_step(stmt) == SQLITE_DONE else { return false }
        stacks[index].color = color
        bumpStackMembershipVersion()
        revision &+= 1
        return true
    }

    func renameStack(_ id: ClipboardStack.ID, to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id != ClipboardStack.favoritesID, !trimmed.isEmpty, let index = stacks.firstIndex(where: { $0.id == id }) else {
            return false
        }
        if stacks[index].name == trimmed { return true }
        guard let stmt = prepare("UPDATE stacks SET name = ? WHERE id = ?") else { return false }
        defer { sqlite3_finalize(stmt) }
        ClipboardSQLite.bindText(trimmed, to: stmt, at: 1)
        ClipboardSQLite.bindText(id.uuidString, to: stmt, at: 2)
        guard sqlite3_step(stmt) == SQLITE_DONE else { return false }
        stacks[index].name = trimmed
        revision &+= 1
        return true
    }

    /// Remove a stack together with every history row assigned to it.
    @discardableResult
    func deleteStack(_ id: ClipboardStack.ID) -> Bool {
        guard id != ClipboardStack.favoritesID, stacks.contains(where: { $0.id == id }) else { return false }
        var contents: (itemIDs: Set<ClipboardItem.ID>, imageURLs: [URL])?
        guard transaction({
            contents = deleteStackItems(id)
            guard contents != nil else { return false }
            return deleteStackRows("DELETE FROM stack_items WHERE stack_id = ?", stackID: id)
                && deleteStackRows("DELETE FROM stacks WHERE id = ?", stackID: id)
        }), let contents
        else { return false }

        if deletedEntry?.stackID == id { discardDeletion() }
        clearStackIndicator(id)
        stacks.removeAll { $0.id == id }
        let removedIDs = Set(stackMembership.compactMap { $0.value == id ? $0.key : nil })
        stackMembership = stackMembership.filter { $0.value != id }
        for itemID in removedIDs { stackAddedAt.removeValue(forKey: itemID) }
        bumpStackMembershipVersion()
        let remaining = items.filter { !contents.itemIDs.contains($0.id) }
        if remaining.count != items.count {
            items = remaining
        } else {
            revision &+= 1
        }
        for url in contents.imageURLs {
            try? FileManager.default.removeItem(at: url)
            ImageThumbnail.removeCachedImage(for: url)
        }
        refreshImageTextIndexState()
        return true
    }

    private func deleteStackItems(
        _ id: ClipboardStack.ID
    ) -> (itemIDs: Set<ClipboardItem.ID>, imageURLs: [URL])? {
        guard let stmt = prepare(
            """
            DELETE FROM items WHERE id IN (SELECT item_id FROM stack_items WHERE stack_id = ?)
            RETURNING id, image_path
            """)
        else { return nil }
        defer { sqlite3_finalize(stmt) }
        guard ClipboardSQLite.bindText(id.uuidString, to: stmt, at: 1) else { return nil }

        var itemIDs = Set<ClipboardItem.ID>()
        var imageURLs: [URL] = []
        var status = sqlite3_step(stmt)
        while status == SQLITE_ROW {
            if let idString = ClipboardSQLite.columnString(stmt, 0), let itemID = UUID(uuidString: idString) {
                itemIDs.insert(itemID)
            }
            if let path = ClipboardSQLite.columnString(stmt, 1), let url = managedBlobURL(for: path) {
                imageURLs.append(url)
            }
            status = sqlite3_step(stmt)
        }
        return status == SQLITE_DONE ? (itemIDs, imageURLs) : nil
    }

    private func deleteStackRows(_ sql: String, stackID: ClipboardStack.ID) -> Bool {
        guard let stmt = prepare(sql) else { return false }
        defer { sqlite3_finalize(stmt) }
        guard ClipboardSQLite.bindText(stackID.uuidString, to: stmt, at: 1) else { return false }
        return sqlite3_step(stmt) == SQLITE_DONE
    }

    func loadStackState() {
        var loadedStacks: [ClipboardStack] = []
        stackMembership = [:]
        stackAddedAt = [:]
        if let stmt = prepare("SELECT id, name, color FROM stacks ORDER BY position, rowid") {
            var customIndex = 0
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let idString = ClipboardSQLite.columnString(stmt, 0),
                    let id = UUID(uuidString: idString),
                    let name = ClipboardSQLite.columnString(stmt, 1)
                {
                    let storedColor = ClipboardSQLite.columnString(stmt, 2)
                        .flatMap(ClipboardStackColor.init(rawValue:))
                    let resolvedColor: ClipboardStackColor
                    if id == ClipboardStack.favoritesID {
                        resolvedColor = .amber
                    } else if let storedColor {
                        resolvedColor = storedColor
                    } else {
                        resolvedColor = ClipboardStackColor.defaultColor(for: customIndex)
                    }
                    if id != ClipboardStack.favoritesID { customIndex += 1 }
                    loadedStacks.append(ClipboardStack(id: id, name: name, color: resolvedColor))
                }
            }
            sqlite3_finalize(stmt)
        }
        stacks = loadedStacks
        ClipboardSQLite.execute(
            "DELETE FROM stack_items WHERE NOT EXISTS (SELECT 1 FROM items WHERE items.id = stack_items.item_id)",
            in: db)
        if let stmt = prepare("SELECT item_id, stack_id, added_at FROM stack_items") {
            let known = Set(stacks.map(\.id))
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let itemString = ClipboardSQLite.columnString(stmt, 0),
                    let itemID = UUID(uuidString: itemString),
                    let stackString = ClipboardSQLite.columnString(stmt, 1),
                    let stackID = UUID(uuidString: stackString),
                    known.contains(stackID)
                else { continue }
                stackMembership[itemID] = stackID
                if sqlite3_column_type(stmt, 2) != SQLITE_NULL {
                    stackAddedAt[itemID] = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
                }
            }
            sqlite3_finalize(stmt)
        }
    }

    func writeMembership(_ itemID: ClipboardItem.ID, stackID: ClipboardStack.ID, addedAt: Date) -> Bool {
        guard let stmt = upsertMembershipStmt else { return false }
        ClipboardSQLite.bindText(itemID.uuidString, to: stmt, at: 1)
        ClipboardSQLite.bindText(stackID.uuidString, to: stmt, at: 2)
        ClipboardSQLite.bindDouble(addedAt.timeIntervalSince1970, to: stmt, at: 3)
        return stepAndReset(stmt)
    }

    func deleteMembership(_ itemID: ClipboardItem.ID) -> Bool {
        guard let stmt = deleteMembershipStmt else { return false }
        ClipboardSQLite.bindText(itemID.uuidString, to: stmt, at: 1)
        return stepAndReset(stmt)
    }
}
