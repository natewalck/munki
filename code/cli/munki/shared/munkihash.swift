//
//  munkihash.swift
//  munki
//
//  Created by Greg Neagle on 7/6/24.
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

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif
import Foundation

#if !canImport(ObjectiveC)
    /// Linux has no Obj-C runtime; autoreleasepool is a no-op shim
    @inline(__always)
    func autoreleasepool<T>(_ body: () -> T) -> T {
        body()
    }
#endif

// put all the hashing functions here

/// Returns the usual lowercase hexadecimal form of a digest
func hexString(_ digest: some Digest) -> String {
    return digest.map { String(format: "%02x", $0) }.joined()
}

extension HashFunction {
    /// Adds the contents of a file, without reading all of it into memory.
    /// Returns false if the file can't be opened.
    @discardableResult
    mutating func update(contentsOfFile path: String) -> Bool {
        guard let handle = FileHandle(forReadingAtPath: path) else {
            return false
        }
        defer { handle.closeFile() }
        let chunkSize = 1024 * 1024 // 1 MB
        var done = false
        while !done {
            // autoreleasepool drains NSData-backed chunks each iteration,
            // preventing all chunks from accumulating until the pool drains
            autoreleasepool {
                let chunk = handle.readData(ofLength: chunkSize)
                if chunk.isEmpty {
                    done = true
                } else {
                    update(data: chunk)
                }
            }
        }
        return true
    }
}

func sha256hash(data: Data) -> String {
    return hexString(SHA256.hash(data: data))
}

func sha256hash(file: String) -> String {
    var hasher = SHA256()
    return hasher.update(contentsOfFile: file) ? hexString(hasher.finalize()) : "N/A"
}

func md5hash(file: String) -> String {
    var hasher = Insecure.MD5()
    return hasher.update(contentsOfFile: file) ? hexString(hasher.finalize()) : ""
}
