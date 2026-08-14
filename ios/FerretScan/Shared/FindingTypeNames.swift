// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Friendly display names for raw engine finding-type keys. Lives in `Shared/`
/// (compiled into both the app and widget targets) so there is ONE map: the app's
/// `Finding.title(forType:)` and the widget's type labels both resolve through it.
/// Previously the widget kept a verbatim copy (`WidgetData.friendlyType`) that had
/// to be hand-synced with `Finding.friendlyNames`.
enum FindingTypeNames {
    static let map: [String: String] = [
        "SSN": "Social Security Number",
        "CREDIT_CARD": "Credit Card",
        "EMAIL": "Email Address",
        "PHONE": "Phone Number",
        "IP_ADDRESS": "IP Address",
        "SECRETS": "Secret / API Key", // pragma: allowlist secret
        "CLOUD_RESOURCES": "Cloud Resource",
        "PERSON_NAME": "Person Name",
        "SOCIAL_MEDIA": "Social Media Handle",
        "INTELLECTUAL_PROPERTY": "Intellectual Property",
        "VIN": "Vehicle ID Number",
        "PASSPORT": "Passport Number",
        "BUSINESS": "Business Contact",
        "METADATA": "File Metadata",
        // Bank account (BANK_ACCOUNT validator emits these finer-grained types)
        "US_BANK_ACCOUNT": "Bank Account Number",
        "ABA_ROUTING": "Bank Routing Number",
        "IBAN": "IBAN",
        "SWIFT_BIC": "SWIFT / BIC Code",
        // Date of birth
        "DATE_OF_BIRTH": "Date of Birth",
        // Driver's license
        "DRIVERS_LICENSE": "Driver’s License",
        // Medical / PHI (MEDICAL_ID validator)
        "INSURANCE_MEMBER_ID": "Insurance Member ID",
        "MRN": "Medical Record Number",
        "MEDICARE_MBI": "Medicare Number",
        "NPI": "Provider NPI",
        "DEA_NUMBER": "DEA Number",
        // One-time codes / 2FA (OTP validator)
        "OTP_SECRET": "One-Time Code Secret",
        "OTPAUTH_URI": "Authenticator (otpauth) URI",
        "RECOVERY_CODES": "Recovery Codes",
        // Physical address (PHYSICAL_ADDRESS validator)
        "US_STREET_ADDRESS": "Street Address",
        "PO_BOX": "PO Box",
        "US_RURAL_ROUTE": "Rural Route Address",
        "US_MILITARY_ADDRESS": "Military Address",
    ]

    /// Friendly title for a raw type key, with a sensible fallback (snake_case →
    /// "Snake Case") for any type not in the map.
    static func title(_ type: String) -> String {
        map[type] ?? type.replacingOccurrences(of: "_", with: " ").capitalized
    }
}
