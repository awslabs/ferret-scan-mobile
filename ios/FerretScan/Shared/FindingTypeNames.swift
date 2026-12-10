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
        // Americas national IDs (NATIONAL_ID validator, engine v2.6.0+)
        "BR_CPF": "Brazil CPF",
        "CL_RUT": "Chile RUT",
        "AR_CUIL": "Argentina CUIL",
        "CA_SIN": "Canada SIN",
        "MX_CURP": "Mexico CURP",
        "MX_RFC": "Mexico RFC",
        // European national IDs (engine v2.7.0+)
        "ES_DNI": "Spain DNI",
        "ES_NIE": "Spain NIE",
        "IT_CODICE_FISCALE": "Italy Codice Fiscale",
        "FI_HETU": "Finland HETU",
        "CH_AHV": "Switzerland AHV",
        "PL_PESEL": "Poland PESEL",
        "DE_STEUER_ID": "Germany Steuer-ID",
        "FR_NIR": "France NIR",
        "SE_PERSONNUMMER": "Sweden Personnummer",
        "NL_BSN": "Netherlands BSN",
        "HR_OIB": "Croatia OIB",
        "DK_CPR": "Denmark CPR",
        "GB_NINO": "UK National Insurance Number",
        "BE_NRN": "Belgium National Register Number",
        "NO_FNR": "Norway Fødselsnummer",
        "TR_KIMLIK": "Türkiye Kimlik No",
        "BG_EGN": "Bulgaria EGN",
        "RO_CNP": "Romania CNP",
        "EE_ISIKUKOOD": "Estonia Isikukood",
        // Asia-Pacific national IDs (engine v2.8.0+)
        "AU_TFN": "Australia Tax File Number",
        "AU_ABN": "Australia ABN",
        "AU_ACN": "Australia ACN",
        "NZ_IRD": "New Zealand IRD Number",
        "IN_AADHAAR": "India Aadhaar",
        "IN_PAN": "India PAN",
        "IN_GSTIN": "India GSTIN",
        "IN_EPIC": "India Voter ID",
        "SG_NRIC_FIN": "Singapore NRIC / FIN",
        "TW_NATIONAL_ID": "Taiwan National ID",
        "HK_HKID": "Hong Kong Identity Card",
        "JP_MY_NUMBER": "Japan My Number",
        "KR_RRN": "South Korea RRN",
        "CN_RESIDENT_ID": "China Resident ID",
        "TH_NATIONAL_ID": "Thailand National ID",
        "MY_MYKAD": "Malaysia MyKad",
        "PK_CNIC": "Pakistan CNIC",
        "ID_NIK": "Indonesia NIK",
        // Physical address (PHYSICAL_ADDRESS validator)
        "US_STREET_ADDRESS": "Street Address",
        "PO_BOX": "PO Box",
        "US_RURAL_ROUTE": "Rural Route Address",
        "US_MILITARY_ADDRESS": "Military Address",
        // Card brands (CREDIT_CARD emits the brand as the type)
        "VISA": "Visa Card",
        "MASTERCARD": "Mastercard",
        "AMERICAN_EXPRESS": "American Express",
        "DISCOVER": "Discover Card",
        "DINERS_CLUB": "Diners Club",
        "JCB": "JCB Card",
        // Cloud + service credentials
        "AWS_ACCESS_KEY": "AWS Access Key",           // pragma: allowlist secret
        "AWS_SECRET_ACCESS_KEY": "AWS Secret Key",    // pragma: allowlist secret
        "AWS_ARN": "AWS Resource (ARN)",
        "API_KEY_OR_SECRET": "API Key or Secret",     // pragma: allowlist secret
        "SSH_PRIVATE_KEY": "SSH Private Key",         // pragma: allowlist secret
        "PGP_PRIVATE_KEY": "PGP Private Key",         // pragma: allowlist secret
        "STRIPE_API_KEY": "Stripe API Key",           // pragma: allowlist secret
        "CERTIFICATE": "Certificate",
        // Document metadata (the METADATA validator emits these finer-grained types)
        "AUTHOR_INFO": "Document Author",
        "COMPANY_INFO": "Company Name",
        "MANAGER_INFO": "Manager Name",
        "LAST_MODIFIED_BY": "Last Modified By",
        "DOCUMENT_COMMENTS": "Document Comments",
        "DOCUMENT_DESCRIPTION": "Document Description",
        "DOCUMENT_KEYWORDS": "Document Keywords",
        "TEMPLATE_INFO": "Template Path",
        "APPLICATION_INFO": "Creating Application",
        "CUSTOM_PROPERTY": "Custom Property",
        "SOFTWARE_USER_PATH": "User Path in File",
        // Media metadata
        "IMAGE_METADATA": "Image Metadata",
        "DEVICE_INFO": "Device Info",
        "GPS": "GPS Location",
        "AUDIO_ARTIST_IDENTITY": "Audio Artist",
        "AUDIO_CONTACT_INFO": "Audio Contact Info",
        "AUDIO_LOCATION_INFO": "Audio Location",
        "VIDEO_CREATOR_INFO": "Video Creator",
        "VIDEO_DEVICE_INFO": "Video Device",
        // Other
        "SOCIAL_MEDIA_CLUSTER": "Social Media Profile",
        "ACCOUNT": "Account Number",
    ]

    /// Tokens that must stay UPPERCASE in the fallback.
    ///
    /// `.capitalized` lowercases the tail of every word, so "AWS_ACCESS_KEY" rendered as
    /// "Aws Access Key" — visibly wrong for an acronym, and it was reaching users because
    /// the map had no AWS entries at all. Fixing the FALLBACK as well as the map matters:
    /// the engine gains detector types faster than this map is updated, and the next
    /// unmapped acronym should not have to be reported as a bug to look right.
    private static let acronyms: Set<String> = [
        "AWS", "API", "ARN", "SSH", "PGP", "GPS", "IP", "ID", "URI", "URL", "IBAN",
        "SWIFT", "BIC", "NPI", "DEA", "MRN", "MBI", "OTP", "PO", "US", "VIN", "SSN",
        "JCB", "PII", "DOB", "ABA", "OCR", "PDF", "EXIF", "MFA", "JWT", "TLS", "SSL",
    ]

    /// Friendly title for a raw type key.
    ///
    /// Falls back to snake_case → "Snake Case" for anything unmapped, but preserves
    /// acronyms so an unmapped key still reads correctly.
    static func title(_ type: String) -> String {
        if let mapped = map[type] { return mapped }
        let words = type.split(separator: "_").map { token -> String in
            let upper = token.uppercased()
            return acronyms.contains(upper) ? upper : token.capitalized
        }
        return words.joined(separator: " ")
    }
}
