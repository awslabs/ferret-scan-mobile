// Copyright Amazon.com, Inc. or its affiliates. All Rights Reserved.
// SPDX-License-Identifier: Apache-2.0

import XCTest
@testable import FerretScan

/// Guards the app-side display metadata for engine validators. The validator
/// list is owned by the Go engine (`Scanner.availableChecks()`); the app only
/// supplies friendly titles/subtitles/icons and finding-type names. When the
/// engine gains a validator, these tests fail loudly so we add its metadata
/// instead of silently shipping a raw SCREAMING_SNAKE label.
final class ValidatorMetadataTests: XCTestCase {

    /// Every validator the engine reports must have an explicit friendly title
    /// and subtitle in CheckInfo — no falling back to the auto-generated title.
    func testEveryEngineValidatorHasFriendlyMetadata() {
        let checks = Scanner.availableChecks()
        XCTAssertFalse(checks.isEmpty, "engine returned no validators")
        for id in checks {
            // Must have an explicit curated title + subtitle entry (not the
            // auto-generated fallback).
            XCTAssertTrue(CheckInfo.hasCuratedMetadata(id),
                          "validator \(id) has no curated title/subtitle — add it to CheckInfo.friendly")
            XCTAssertFalse(CheckInfo.subtitle(id).isEmpty,
                           "validator \(id) has an empty subtitle — add it to CheckInfo.friendly")
            // Every validator gets a non-default SF Symbol.
            XCTAssertNotEqual(CheckInfo.icon(id), "shield",
                              "validator \(id) has no dedicated icon — add a case to CheckInfo.icon")
        }
    }

    /// Each validator must map to a UNIQUE icon so the detector list reads at a
    /// glance — no two share a glyph.
    func testEveryValidatorIconIsUnique() {
        let checks = Scanner.availableChecks()
        var iconToID: [String: String] = [:]
        for id in checks {
            let icon = CheckInfo.icon(id)
            if let existing = iconToID[icon] {
                XCTFail("icon \"\(icon)\" is shared by \(existing) and \(id) — give each validator a distinct SF Symbol")
            }
            iconToID[icon] = id
        }
    }

    /// The six validators added upstream (bank/DOB/DL/medical/OTP/address) and
    /// the finer-grained finding types they emit must all resolve to curated,
    /// human-readable names (not the snake_case fallback).
    func testNewValidatorFindingTypesHaveNames() {
        let newTypes = [
            "US_BANK_ACCOUNT", "ABA_ROUTING", "IBAN", "SWIFT_BIC",
            "DATE_OF_BIRTH", "DRIVERS_LICENSE",
            "INSURANCE_MEMBER_ID", "MRN", "MEDICARE_MBI", "NPI", "DEA_NUMBER",
            "OTP_SECRET", "OTPAUTH_URI", "RECOVERY_CODES",
            "US_STREET_ADDRESS", "PO_BOX", "US_RURAL_ROUTE", "US_MILITARY_ADDRESS",
            "BR_CPF", "CL_RUT", "AR_CUIL", "CA_SIN", "MX_CURP", "MX_RFC",
            // European national IDs (engine v2.7.0+)
            "ES_DNI", "ES_NIE", "IT_CODICE_FISCALE", "FI_HETU", "CH_AHV",
            "PL_PESEL", "DE_STEUER_ID", "FR_NIR", "SE_PERSONNUMMER", "NL_BSN",
            "HR_OIB", "DK_CPR", "GB_NINO", "BE_NRN", "NO_FNR", "TR_KIMLIK",
            "BG_EGN", "RO_CNP", "EE_ISIKUKOOD",
            // Asia-Pacific national IDs (engine v2.8.0+)
            "AU_TFN", "AU_ABN", "AU_ACN", "NZ_IRD", "IN_AADHAAR", "IN_PAN",
            "IN_GSTIN", "IN_EPIC", "SG_NRIC_FIN", "TW_NATIONAL_ID", "HK_HKID",
            "JP_MY_NUMBER", "KR_RRN", "CN_RESIDENT_ID", "TH_NATIONAL_ID",
            "MY_MYKAD", "PK_CNIC", "ID_NIK",
        ]
        for type in newTypes {
            XCTAssertNotNil(FindingTypeNames.map[type],
                            "finding type \(type) is not in FindingTypeNames.map — add a curated name")
        }
    }
}
