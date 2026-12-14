//
//  ColorExtensionTests.swift
//  TempBoxTests
//

import XCTest
import SwiftUI
@testable import TempBox

final class ColorExtensionTests: XCTestCase {

    func testHexRoundTrip_everyValueOfEveryChannel() {
        for value in 0...255 {
            let byte = String(format: "%02X", value)
            for hex in ["#\(byte)0000", "#00\(byte)00", "#0000\(byte)"] {
                XCTAssertEqual(Color(hex: hex).toHex(includeAlpha: false), hex)
            }
        }
    }

    func testHexRoundTrip_commonColors() {
        for hex in ["#112233", "#BA1F33", "#0D6B75", "#FA4300", "#FDFDFD", "#111111", "#FFFFFF", "#000000"] {
            XCTAssertEqual(Color(hex: hex).toHex(includeAlpha: false), hex)
        }
    }

    func testHexRoundTrip_isStableAcrossRepeatedSaves() {
        var hex = "#112233"
        for _ in 0..<20 { hex = Color(hex: hex).toHex(includeAlpha: false)! }
        XCTAssertEqual(hex, "#112233")
    }

    func testHex_withAlpha() {
        XCTAssertEqual(Color(hex: "#11223380").toHex(), "#11223380")
        XCTAssertEqual(Color(hex: "#112233").toHex(), "#112233FF")
    }

    func testHex_acceptsMissingHashAndWhitespace() {
        XCTAssertEqual(Color(hex: " 112233 ").toHex(includeAlpha: false), "#112233")
        XCTAssertEqual(Color(hex: "112233").toHex(includeAlpha: false), "#112233")
    }

    func testHex_invalidInputBecomesBlack() {
        XCTAssertEqual(Color(hex: "xyz").toHex(includeAlpha: false), "#000000")
        XCTAssertEqual(Color(hex: "").toHex(includeAlpha: false), "#000000")
        XCTAssertEqual(Color(hex: "#12345").toHex(includeAlpha: false), "#000000")
    }

    func testForBackground_picksReadableColor() {
        XCTAssertEqual(Color(forBackground: Color(hex: "#FFFFFF")).toHex(includeAlpha: false), "#000000")
        XCTAssertEqual(Color(forBackground: Color(hex: "#000000")).toHex(includeAlpha: false), "#FFFFFF")
    }
}
