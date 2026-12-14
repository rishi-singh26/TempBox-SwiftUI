//
//  MailTMDTOs.swift
//  TempBox — Core v5
//
//  Sendable wire types. These are what cross actor boundaries.
//  Dates are decoded to `Date` once, here.
//

import Foundation

struct HydraCollection<T: Decodable & Sendable>: Decodable, Sendable {
    let members: [T]
    let totalItems: Int

    enum CodingKeys: String, CodingKey {
        case members = "hydra:member"
        case totalItems = "hydra:totalItems"
    }
}

struct EmailAddressDTO: Codable, Hashable, Sendable {
    var name: String?
    var address: String
}

/// Item of GET /messages (list). Up to 30 per page.
struct MessageSummaryDTO: Codable, Sendable, Identifiable {
    var id: String
    var accountId: String
    var from: EmailAddressDTO
    var subject: String
    var intro: String?
    var seen: Bool
    var hasAttachments: Bool
    var size: Int
    var createdAt: Date
    var updatedAt: Date
}

struct AttachmentDTO: Codable, Sendable {
    var id: String
    var filename: String
    var contentType: String
    var size: Int
    var downloadUrl: String
}

/// GET /messages/{id}
struct MessageDetailDTO: Codable, Sendable {
    var id: String
    var accountId: String
    var from: EmailAddressDTO
    var to: [EmailAddressDTO]
    var cc: [EmailAddressDTO]?
    var bcc: [EmailAddressDTO]?
    var subject: String
    var seen: Bool
    var text: String?
    var html: [String]?
    var hasAttachments: Bool
    var attachments: [AttachmentDTO]?
    var size: Int
    var downloadUrl: String
    var createdAt: Date
    var updatedAt: Date
}

struct AccountDTO: Codable, Sendable {
    var id: String
    var address: String
    var quota: Int
    var used: Int
    var isDisabled: Bool?
    var isDeleted: Bool?
    var createdAt: Date
    var updatedAt: Date
}

struct DomainDTO: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var domain: String
    var isActive: Bool
    var isPrivate: Bool
}

struct TokenDTO: Codable, Sendable {
    var id: String
    var token: String
}

struct SeenPatch: Encodable, Sendable { var seen: Bool }
struct Credentials: Encodable, Sendable { var address: String; var password: String }
