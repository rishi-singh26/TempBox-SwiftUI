//
//  StringSafetyTests.swift
//  TempBoxTests
//
//  Escaping, file-name sanitising and password edge cases.
//

import XCTest
@testable import TempBox

final class StringSafetyTests: XCTestCase {

    // MARK: - htmlEscaped

    func testHtmlEscaped_escapesEverySignificantCharacter() {
        XCTAssertEqual("&".htmlEscaped, "&amp;")
        XCTAssertEqual("<".htmlEscaped, "&lt;")
        XCTAssertEqual(">".htmlEscaped, "&gt;")
        XCTAssertEqual("\"".htmlEscaped, "&quot;")
        XCTAssertEqual("'".htmlEscaped, "&#39;")
    }

    func testHtmlEscaped_ampersandIsEscapedOnceAndFirst() {
        XCTAssertEqual("<&>".htmlEscaped, "&lt;&amp;&gt;")
        XCTAssertEqual("&amp;".htmlEscaped, "&amp;amp;")
    }

    func testHtmlEscaped_leavesOtherTextAlone() {
        XCTAssertEqual("".htmlEscaped, "")
        XCTAssertEqual("Hello, wörld 👋 #1".htmlEscaped, "Hello, wörld 👋 #1")
    }

    func testHtmlEscaped_neutralisesAttackStrings() {
        let attacks = ["<img src=x onerror=alert(1)>", "\"><script>x()</script>", "' onload='x()"]
        for attack in attacks {
            let escaped = attack.htmlEscaped
            XCTAssertFalse(escaped.contains("<"), attack)
            XCTAssertFalse(escaped.contains(">"), attack)
            XCTAssertFalse(escaped.contains("\""), attack)
            XCTAssertFalse(escaped.contains("'"), attack)
        }
    }

    // MARK: - sanitizedFileName

    func testSanitizedFileName_plainSubjectIsKept() {
        XCTAssertEqual("Invoice 42".sanitizedFileName(), "Invoice 42")
    }

    func testSanitizedFileName_replacesPathSeparators() {
        XCTAssertEqual("a/b".sanitizedFileName(), "a-b")
        XCTAssertEqual("a\\b".sanitizedFileName(), "a-b")
        XCTAssertFalse("../../etc/passwd".sanitizedFileName().contains("/"))
    }

    func testSanitizedFileName_replacesReservedAndControlCharacters() {
        XCTAssertEqual("Re: Hi?*".sanitizedFileName(), "Re- Hi--")
        XCTAssertEqual("line1\nline2".sanitizedFileName(), "line1-line2")
        XCTAssertEqual("tab\there".sanitizedFileName(), "tab-here")
    }

    func testSanitizedFileName_fallsBackWhenNothingUsable() {
        XCTAssertEqual("".sanitizedFileName(), "message")
        XCTAssertEqual("   ".sanitizedFileName(), "message")
        XCTAssertEqual("...".sanitizedFileName(), "message")
        XCTAssertEqual("///".sanitizedFileName(), "message")
        XCTAssertEqual("".sanitizedFileName(fallback: "x"), "x")
    }

    func testSanitizedFileName_capsLength() {
        XCTAssertEqual(String(repeating: "a", count: 200).sanitizedFileName().count, 80)
        XCTAssertEqual("abcdef".sanitizedFileName(maxLength: 3), "abc")
    }

    func testSanitizedFileName_canBeUsedAsASinglePathComponent() throws {
        let name = "../x/\\y:z".sanitizedFileName() + ".eml"
        let url = URL.temporaryDirectory.appending(path: name)
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL, URL.temporaryDirectory.standardizedFileURL)
    }

    // MARK: - generatePassword edge cases

    func testGeneratePassword_lengthBelowRequiredClasses_doesNotCrashAndKeepsEachClass() {
        let pw = String.generatePassword(of: 1, useUpperCase: true, useNumbers: true, useSpecialCharacters: true)
        XCTAssertEqual(pw.count, 3)
        XCTAssertTrue(pw.contains { $0.isUppercase })
        XCTAssertTrue(pw.contains { $0.isNumber })
        XCTAssertTrue(pw.contains { "!@#$%^&*()_-+=<>?".contains($0) })
    }

    func testGeneratePassword_zeroLength() {
        XCTAssertEqual(String.generatePassword(of: 0), "")
        XCTAssertEqual(String.generatePassword(of: 0, useNumbers: true).count, 1)
    }

    func testGeneratePassword_exactLengthStillHonoured() {
        for length in [3, 12, 40] {
            let pw = String.generatePassword(of: length, useUpperCase: true, useNumbers: true, useSpecialCharacters: true)
            XCTAssertEqual(pw.count, length)
        }
    }
}
