//
//  receiptdb.swift
//  munki
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//       https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.

import Foundation

private let display = DisplayAndLog(logname: "removepackages.log")

/*
 #################################################################
 # our package db schema -- a subset of Apple's schema in Leopard
 #
 # 2024-07-17 Notes:
 #     This could almost certainly be further simplified, as the only
 #     used/useful things currently stored in the pkgs_paths table
 #     are pkg_key and path_key -- uid, gid, and perms are unused.
 #     The pkgs table could probably also be simplified; for our needs
 #     we don't need timestamp, owner, version, replaces, or even
 #     (I think) pkgname
 #     Our needs are really limited to finding all the paths that a
 #     given pkgid installs that are not installed by any other pkgid.
 #
 # CREATE TABLE paths (path_key INTEGER PRIMARY KEY AUTOINCREMENT,
 #                     path VARCHAR NOT NULL UNIQUE )
 # CREATE TABLE pkgs (pkg_key INTEGER PRIMARY KEY AUTOINCREMENT,
 #                    timestamp INTEGER NOT NULL,
 #                    owner INTEGER NOT NULL,
 #                    pkgid VARCHAR NOT NULL,
 #                    vers VARCHAR NOT NULL,
 #                    ppath VARCHAR NOT NULL,
 #                    pkgname VARCHAR NOT NULL,
 #                    replaces INTEGER )
 # CREATE TABLE pkgs_paths (pkg_key INTEGER NOT NULL,
 #                          path_key INTEGER NOT NULL,
 #                          uid INTEGER,
 #                          gid INTEGER,
 #                          perms INTEGER )
 #################################################################
 */

/// If set, the package DB is kept here instead of in the Managed Installs directory.
/// Only tests should set this.
var pkgDBPathOverride: String? {
    get { lockedPkgDBPathOverride.value }
    set { lockedPkgDBPathOverride.value = newValue }
}

private let lockedPkgDBPathOverride = Locked<String?>(nil)

/// Returns path to our package DB
func pkgDBPath() -> String {
    return pkgDBPathOverride ?? managedInstallsDir(subpath: "b.receiptdb")
}

/// Checks to see if our internal package (receipt) DB should be rebuilt.
func shouldRebuildReceiptDB() -> Bool {
    let dbPath = pkgDBPath()
    let filemanager = FileManager.default
    if !filemanager.fileExists(atPath: dbPath) {
        return true
    }
    // has anything been installed since we built our database?
    let installHistoryPath = "/Library/Receipts/InstallHistory.plist"
    if filemanager.fileExists(atPath: installHistoryPath) {
        var installHistoryModDate = Date()
        var pkgDBModDate = Date.distantPast
        if let attributes = try? filemanager.attributesOfItem(atPath: installHistoryPath) {
            installHistoryModDate = (attributes as NSDictionary).fileModificationDate() ?? Date()
        }
        if let attributes = try? filemanager.attributesOfItem(atPath: dbPath) {
            pkgDBModDate = (attributes as NSDictionary).fileModificationDate() ?? Date.distantPast
        }
        return installHistoryModDate > pkgDBModDate
    }
    // /Library/Receipts/InstallHistory.plist doesn't exist!
    // better just rebuild the db since we don't know how accurate it is
    return true
}

/// Creates the tables needed for our internal package database.
func createReceiptDBTables(_ conn: SQL3Connection) throws {
    try conn.execute("""
    CREATE TABLE paths
        (path_key INTEGER PRIMARY KEY AUTOINCREMENT,
         path VARCHAR NOT NULL UNIQUE )
    """)
    try conn.execute("""
    CREATE TABLE pkgs
        (pkg_key INTEGER PRIMARY KEY AUTOINCREMENT,
         timestamp INTEGER NOT NULL,
         owner INTEGER NOT NULL,
         pkgid VARCHAR NOT NULL,
         vers VARCHAR NOT NULL,
         ppath VARCHAR NOT NULL,
         pkgname VARCHAR NOT NULL,
         replaces INTEGER )
    """)
    try conn.execute("""
    CREATE TABLE pkgs_paths
        (pkg_key INTEGER NOT NULL,
         path_key INTEGER NOT NULL,
         uid INTEGER,
         gid INTEGER,
         perms INTEGER )
    """)
}

struct PkgData {
    var timestamp: Int = 0
    var owner: Int = 0
    var pkgid: String
    var version: String
    var ppath: String
    var files: [String] = []
}

/// Adds packages to a receipt database. Its connection and statements are reused for each
/// package, because setting them up again takes longer than adding a typical package.
final class ReceiptDBWriter {
    private let connection: SQL3Connection
    private let insertPkg: SQL3Statement
    private let findPath: SQL3Statement
    private let insertPath: SQL3Statement
    private let insertPkgPath: SQL3Statement

    init(dbPath: String) throws {
        connection = try SQL3Connection(dbPath)
        try connection.execute("PRAGMA journal_mode = WAL;")
        try connection.execute("PRAGMA synchronous = normal;")
        insertPkg = try SQL3Statement(
            connection: connection,
            SQLString: "INSERT INTO pkgs (timestamp, owner, pkgid, vers, ppath, pkgname) values (?, ?, ?, ?, ?, ?)"
        )
        findPath = try SQL3Statement(
            connection: connection,
            SQLString: "SELECT path_key FROM paths WHERE path = ?"
        )
        insertPath = try SQL3Statement(
            connection: connection,
            SQLString: "INSERT INTO paths (path) values (?)"
        )
        insertPkgPath = try SQL3Statement(
            connection: connection,
            SQLString: "INSERT INTO pkgs_paths (pkg_key, path_key, uid, gid, perms) values (?, ?, ?, ?, ?)"
        )
    }

    /// Adds a package and its files, all in one transaction.
    /// If this throws, close the writer: that discards the partly added package.
    func add(_ pkgdata: PkgData) throws {
        try connection.execute("BEGIN TRANSACTION")
        let pkgKey = try addPkg(pkgdata)
        for file in pkgdata.files where !file.isEmpty {
            // prepend ppath
            let path = pkgdata.ppath.isEmpty
                ? file
                : (pkgdata.ppath as NSString).appendingPathComponent(file)
            try addPath(key: keyForPath(path), pkgKey: pkgKey)
        }
        try connection.execute("END TRANSACTION")
    }

    /// Closes the database. The writer can't be used after this.
    func close() throws {
        for statement in [insertPkg, findPath, insertPath, insertPkgPath] {
            // (an error here would be from the statement's last use, which was already reported)
            try? statement.finalize()
        }
        try connection.close()
    }

    /// Inserts a row into the pkgs table and returns its rowid
    /// (which should be an alias for the integer primary key "pkg_key")
    private func addPkg(_ pkgdata: PkgData) throws -> Int64 {
        try insertPkg.reset()
        try insertPkg.bindInt64(pkgdata.timestamp, position: 1)
        try insertPkg.bindInt64(pkgdata.owner, position: 2)
        try insertPkg.bindText(pkgdata.pkgid, position: 3)
        try insertPkg.bindText(pkgdata.version, position: 4)
        try insertPkg.bindText(pkgdata.ppath, position: 5)
        try insertPkg.bindText(pkgdata.pkgid, position: 6)
        if insertPkg.step() != SQL3Status.done {
            throw MunkiError("Could not insert pkg data into db: \(connection.errorMessage())")
        }
        return connection.lastrowid()
    }

    /// Returns the path's key in the paths table, adding the path if it's not there yet
    private func keyForPath(_ path: String) throws -> Int64 {
        try findPath.reset()
        try findPath.bindText(path, position: 1)
        switch findPath.step() {
        case SQL3Status.row:
            let pathKey = findPath.int64(column: 0)
            // finish the read, so it doesn't outlast this transaction
            try findPath.reset()
            return pathKey
        case SQL3Status.done:
            try insertPath.reset()
            try insertPath.bindText(path, position: 1)
            if insertPath.step() != SQL3Status.done {
                throw MunkiError("Could not insert path data into db: \(connection.errorMessage())")
            }
            return connection.lastrowid()
        default:
            // a failed lookup is not the same as "not found"
            throw MunkiError("Could not look up path in db: \(connection.errorMessage())")
        }
    }

    /// Records that a package installed a path. (The owner, group and mode aren't used.)
    private func addPath(key pathKey: Int64, pkgKey: Int64) throws {
        try insertPkgPath.reset()
        try insertPkgPath.bindInt64(Int(pkgKey), position: 1)
        try insertPkgPath.bindInt64(Int(pathKey), position: 2)
        try insertPkgPath.bindInt64(0, position: 3)
        try insertPkgPath.bindInt64(0, position: 4)
        try insertPkgPath.bindText("0000", position: 5)
        if insertPkgPath.step() != SQL3Status.done {
            throw MunkiError("Could not insert pkgs_path data into db: \(connection.errorMessage())")
        }
    }
}

/// Adds one package to the database. To add several, use a ReceiptDBWriter.
func insertPkgDataIntoPkgDB(pkgdata: PkgData, dbPath: String = pkgDBPath()) throws {
    let writer = try ReceiptDBWriter(dbPath: dbPath)
    try writer.add(pkgdata)
    try writer.close()
}

/// Given a plist generated by `pkgutil --pkg-info-plist`,
/// returns a PkgData structure
func getPkgMetaData(_ pkg: PlistDict) throws -> PkgData {
    var timestamp = 0
    var version = "0"
    var ppath = ""

    guard let pkgid = pkg["pkgid"] as? String else {
        // something terribly wrong
        throw MunkiError("Could not parse expected info data from pkgutil")
    }
    if let pkgVersion = pkg["pkg-version"] as? String {
        version = pkgVersion
    }
    if let installTime = pkg["install-time"] as? Int {
        timestamp = installTime
    }
    if let installLocation = pkg["install-location"] as? String {
        ppath = installLocation
        if ppath.hasPrefix("./") {
            ppath.removeFirst(2)
        }
        if ppath.hasSuffix("/") {
            ppath.removeLast()
        }
    }
    return PkgData(
        timestamp: timestamp, pkgid: pkgid, version: version, ppath: ppath
    )
}

/// Uses lsbom to get a list of files for pkgid
func getBomFilesForPkg(_ pkgid: String) -> [String]? {
    let bomPath = "/private/var/db/receipts/\(pkgid).bom"
    if !pathExists(bomPath) {
        return nil
    }
    let result = runCLI(
        "/usr/bin/lsbom", arguments: ["-s", bomPath]
    )
    // if we may not have got the whole list, don't trust it; the caller will fall back to pkgutil
    if result.exitcode != 0 || !result.outputComplete {
        return nil
    }
    var filelist = result.output.components(separatedBy: "\n").filter { !$0.isEmpty && $0 != "." }
    for i in 0 ..< filelist.count {
        if filelist[i].hasPrefix("./") {
            filelist[i].removeFirst(2)
        }
    }
    return filelist
}

/// Returns a list of files installed by pkg
func getFilesForPkg(_ pkgid: String) async throws -> [String] {
    if !pkgid.hasPrefix("com.apple."),
       // try to use lsbom to get the list of files
       // (this is faster than using pkgutil)
       let bomFileList = getBomFilesForPkg(pkgid)
    {
        return bomFileList
    }
    // use pkgutil to get the list of files
    let result = try await runCliAsync("/usr/sbin/pkgutil", arguments: ["--files", pkgid], timeout: 10)
    if result.exitcode != 0 {
        throw MunkiError(
            "Error calling pkgutil to get list of files for \(pkgid): \(result.error)"
        )
    }
    // A truncated list would make this package look like it owns fewer files than it does
    if !result.outputComplete {
        throw MunkiError("Could not read the complete list of files for \(pkgid) from pkgutil")
    }
    return result.output.components(separatedBy: "\n").filter { !$0.isEmpty }
}

/// How many packages' file lists we ask for at the same time
let MAX_CONCURRENT_FILE_LISTINGS = 6

/// Gets the list of files for each package, a few packages at a time, because most of the
/// time is spent waiting on lsbom and pkgutil. `handle` is called, one package at a time, with
/// each package's index and files, in the order of `pkgids` (no matter which finishes first).
/// If listing any package fails, or `handle` throws, the error is thrown and the
/// listings still running are cancelled.
func forEachFileList(
    pkgids: [String],
    maxConcurrent: Int = MAX_CONCURRENT_FILE_LISTINGS,
    listFiles: @escaping @Sendable (String) async throws -> [String] = getFilesForPkg,
    handle: (Int, [String]) async throws -> Void
) async throws {
    if pkgids.isEmpty {
        return
    }
    let limit = max(1, maxConcurrent)
    try await withThrowingTaskGroup(of: (Int, [String]).self) { group in
        var nextToStart = 0
        func startNext() {
            let index = nextToStart
            nextToStart += 1
            let pkgid = pkgids[index]
            group.addTask { try await (index, listFiles(pkgid)) }
        }
        while nextToStart < min(limit, pkgids.count) {
            startNext()
        }
        // lists that have arrived but aren't next in line yet
        var waiting = [Int: [String]]()
        var nextToHandle = 0
        for try await (index, files) in group {
            waiting[index] = files
            if nextToStart < pkgids.count {
                startNext()
            }
            while let ready = waiting.removeValue(forKey: nextToHandle) {
                try await handle(nextToHandle, ready)
                nextToHandle += 1
            }
        }
    }
}

/// Imports package data from pkgutil into the package database at `dbPath`.
///
/// This deliberately fails closed: if any one package can't be imported (for example, pkgutil
/// can't list its files), the whole import fails, and so does removePackages(). We don't skip
/// the package and carry on, because getPathsToRemove() treats a path as removable when no
/// other package in the database lists it. A database missing a package could therefore get
/// files that package also installed deleted out from under it. The error names the package
/// that couldn't be imported, so the problem can be found and fixed.
func importFromPkgutil(dbPath: String = pkgDBPath()) async throws {
    // get info plists about all installed pkgs
    let results = await runCliAsync(
        "/usr/sbin/pkgutil", arguments: ["--regexp", "--pkg-info-plist", ".*"]
    )
    if results.exitcode != 0 {
        throw MunkiError("Error calling pkgutil to get info plists for all packages: \(results.error)")
    }
    // A truncated list would leave out packages, and make files they share look unshared
    if !results.outputComplete {
        throw MunkiError("Could not read the complete list of installed packages from pkgutil")
    }
    // output is multiple XML-formatted plists, concatenated
    let pkglist = allPlists(inString: results.output)
        .compactMap { try? readPlist(fromString: $0) as? PlistDict }
        .filter { $0["pkgid"] is String && $0["pkg-version"] is String }
    // import each package into the receipt database. Getting the files for several packages
    // at once is much faster; the database is written to one package at a time, in order.
    let pkgMetaData = try pkglist.map { try getPkgMetaData($0) }
    let pkgCount = pkgMetaData.count
    var current = 0
    let writer = try ReceiptDBWriter(dbPath: dbPath)
    displayPercentDone(current: current, maximum: pkgCount)
    try await forEachFileList(pkgids: pkgMetaData.map(\.pkgid)) { index, files in
        if stopRequested() {
            throw UserCancelled()
        }
        current += 1
        var pkgdata = pkgMetaData[index]
        pkgdata.files = files
        display.detail("Importing \(pkgdata.pkgid)...")
        try writer.add(pkgdata)
        displayPercentDone(current: current, maximum: pkgCount)
    }
    try writer.close()
}

/// Builds or rebuilds our internal package database.
func initReceiptDB(forcerebuild: Bool = false) async throws {
    if !shouldRebuildReceiptDB(), !forcerebuild {
        // we'll use existing db
        return
    }

    display.minorStatus("Gathering information on installed packages")
    try await rebuildReceiptDB(at: pkgDBPath()) { try await importFromPkgutil(dbPath: $0) }
}

/// Builds a new receipt database at `path`, replacing any existing (out-of-date or damaged) one.
///
/// Any existing database is deleted first, so we never need room for two copies. The new
/// database is then built in a temporary file next to `path`; `populate` is given that file's
/// path and fills it in. Only when it is complete is it renamed into place. If `populate` fails
/// or is cancelled, or we are interrupted, no database is left at `path` (and no partial one),
/// so the next call builds from scratch. That matters because shouldRebuildReceiptDB() trusts a
/// database that is newer than the install history, and a half-built one would look new.
/// Trusting a database that's missing packages would mean treating files as unshared when
/// another (unimported) package also installed them.
///
/// Note: this doesn't guard against two rebuilds running at the same time. Both would use the
/// same temporary file, and the second would delete the first's work in progress. That's not a
/// concern today: managedsoftwareupdate calls removePackages() in-process, one item at a time,
/// and it's unlikely that an admin runs the removepackages tool at the same moment.
/// If concurrent use ever becomes realistic, a lock file would be needed.
func rebuildReceiptDB(at path: String, populate: (String) async throws -> Void) async throws {
    let filemanager = FileManager.default
    let tmpPath = path + ".building"
    func removeFiles(at basePath: String, suffixes: [String]) {
        for suffix in suffixes {
            try? filemanager.removeItem(atPath: basePath + suffix)
        }
    }
    // leftovers from an earlier attempt that didn't finish
    removeFiles(at: tmpPath, suffixes: ["", "-wal", "-shm", "-journal"])
    defer { removeFiles(at: tmpPath, suffixes: ["", "-wal", "-shm", "-journal"]) }

    // Remove the old database first. The log files go too, so they can't be applied to the new one.
    removeFiles(at: path, suffixes: ["-wal", "-shm", "-journal"])
    if filemanager.fileExists(atPath: path) {
        do {
            try filemanager.removeItem(atPath: path)
        } catch {
            throw MunkiError("Could not remove out-of-date receipt database: \(error)")
        }
    }

    let conn = try SQL3Connection(tmpPath)
    try conn.execute("PRAGMA journal_mode = WAL;")
    try conn.execute("PRAGMA synchronous = normal;")
    try createReceiptDBTables(conn)
    try conn.close()

    try await populate(tmpPath)

    // make sure everything is in the main database file, not just the write-ahead log
    let checkpointConn = try SQL3Connection(tmpPath)
    try checkpointConn.execute("PRAGMA wal_checkpoint(TRUNCATE);")
    try checkpointConn.close()

    // the new database only ever appears at `path` complete
    if rename(tmpPath, path) != 0 {
        throw MunkiError("Could not move new receipt database into place: \(String(cString: strerror(errno)))")
    }
}

/// Returns the placeholders for a list of `count` values to be used in a SQL "IN" clause,
/// like "(?1, ?2, ?3)". The values are bound to the statement by position, starting at 1,
/// so they never have to be quoted or escaped, and the same list can be used more than once
/// in a query without binding the values again.
func placeholderList(count: Int) -> String {
    return "(" + (0 ..< count).map { "?\($0 + 1)" }.joined(separator: ", ") + ")"
}

/// Returns the text in the first column of every row the statement returns.
/// Throws if reading stops because of an error instead of because there are no more rows;
/// a partial list could be mistaken for the complete answer.
private func firstColumnOfEveryRow(of query: SQL3Statement, connection: SQL3Connection) throws -> [String] {
    var values = [String]()
    while true {
        let result = query.step()
        if result == SQL3Status.row {
            values.append(query.text(column: 0))
        } else if result == SQL3Status.done {
            return values
        } else {
            throw MunkiError("Error reading from internal database: \(connection.errorMessage())")
        }
    }
}

/// Given a list of package ids, returns
/// a list of pkg_keys from the pkgs table in our database.
func getPkgKeysFromPkgDB(pkgids: [String]) throws -> [String] {
    let sqlString = "SELECT pkg_key FROM pkgs WHERE pkgid IN " + placeholderList(count: pkgids.count)
    let connection = try SQL3Connection(pkgDBPath())
    let query = try SQL3Statement(connection: connection, SQLString: sqlString)
    for (index, pkgid) in pkgids.enumerated() {
        try query.bindText(pkgid, position: Int32(index + 1))
    }
    return try firstColumnOfEveryRow(of: query, connection: connection)
}

/// Queries our database for paths to remove.
func getPathsToRemove(pkgKeys: [String]) throws -> [String] {
    // keys that aren't numbers can't match anything in the database
    let numericKeys = pkgKeys.compactMap { Int($0) }
    let keyList = placeholderList(count: numericKeys.count)
    let selectedPkgs = "SELECT DISTINCT path_key FROM pkgs_paths WHERE pkg_key IN " + keyList
    let otherPkgs = "SELECT DISTINCT path_key FROM pkgs_paths WHERE pkg_key NOT IN " + keyList
    let combinedQuerySQL = """
        SELECT path FROM paths WHERE (
            path_key IN (\(selectedPkgs)) AND path_key NOT IN (\(otherPkgs)))
    """

    let connection = try SQL3Connection(pkgDBPath())
    let query = try SQL3Statement(connection: connection, SQLString: combinedQuerySQL)
    for (index, key) in numericKeys.enumerated() {
        try query.bindInt64(key, position: Int32(index + 1))
    }
    return try firstColumnOfEveryRow(of: query, connection: connection)
}

/// Deletes the rows with the given pkg_key from one of our tables
private func deleteRows(from table: String, pkgKey: Int, connection: SQL3Connection) throws {
    let statement = try SQL3Statement(
        connection: connection,
        SQLString: "DELETE FROM \(table) WHERE pkg_key = ?"
    )
    try statement.bindInt64(pkgKey, position: 1)
    if statement.step() != SQL3Status.done {
        throw MunkiError("Could not delete pkg_key \(pkgKey) from \(table): \(connection.errorMessage())")
    }
}

/// Removes a package's data from the pkgs_paths and pkgs tables.
/// Either both are removed or, if there's an error, neither is.
func deletePkgKeyFromDB(connection: SQL3Connection, pkgKey: Int) throws {
    // a savepoint (unlike BEGIN) is safe even if the caller already has a transaction open
    try connection.execute("SAVEPOINT delete_pkg_key")
    do {
        try deleteRows(from: "pkgs_paths", pkgKey: pkgKey, connection: connection)
        try deleteRows(from: "pkgs", pkgKey: pkgKey, connection: connection)
    } catch {
        try? connection.execute("ROLLBACK TO delete_pkg_key")
        try? connection.execute("RELEASE delete_pkg_key")
        throw error
    }
    try connection.execute("RELEASE delete_pkg_key")
}
