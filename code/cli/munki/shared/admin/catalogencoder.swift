//
//  catalogencoder.swift
//  munki
//
//  Copyright 2024-2026 The Munki Project. All rights reserved.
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

/// Builds catalogs from items that have already been converted to XML.
///
/// An item usually belongs to several catalogs ("all" plus those it names), and converting
/// it to XML is much of the work of building them. An item's XML is the same in every
/// catalog, so we convert it once and join the results. The output is byte-for-byte what
/// `plistToData` returns for the whole array.
struct CatalogEncoder: Sendable {
    /// What comes before and after the items in an XML plist whose root is an array
    private let header: Data
    private let footer: Data

    init() throws {
        let sample = "item"
        let data = try plistToData([sample])
        guard let itemRange = data.range(of: Data("\t<string>\(sample)</string>\n".utf8)) else {
            throw PlistError.writeError(description: "Unexpected XML plist format")
        }
        header = Data(data[..<itemRange.lowerBound])
        footer = Data(data[itemRange.upperBound...])
    }

    /// Returns the XML for one item as it appears inside a catalog
    func encodeItem(_ item: PlistDict) throws -> Data {
        let data = try plistToData([item])
        guard data.count >= header.count + footer.count,
              data.starts(with: header),
              data.suffix(footer.count) == footer
        else {
            throw PlistError.writeError(description: "Unexpected XML plist format")
        }
        return Data(data.dropFirst(header.count).dropLast(footer.count))
    }

    /// Returns a complete catalog made of items returned by `encodeItem`
    func catalog(fromEncodedItems items: [Data]) throws -> Data {
        if items.isEmpty {
            return try plistToData([PlistDict]())
        }
        var catalog = Data(capacity: items.reduce(header.count + footer.count) { $0 + $1.count })
        catalog.append(header)
        for item in items {
            catalog.append(item)
        }
        catalog.append(footer)
        return catalog
    }
}
