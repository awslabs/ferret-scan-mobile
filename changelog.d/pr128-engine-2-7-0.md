### Changed

- **Ferret Scan engine v2.7.0.** The app and the pre-commit gate move from v2.6.2 to
  v2.7.0, with both `EngineVersion.swift` files and `THIRD-PARTY` updated. The engine
  adds 19 European `NATIONAL_ID` types (Spain DNI/NIE, Italy codice fiscale, Finland
  HETU, Switzerland AHV, Poland PESEL, Germany Steuer-ID, France NIR, Sweden
  personnummer, Netherlands BSN, Croatia OIB, Denmark CPR, UK NINO, Belgium NRN,
  Norway fødselsnummer, Türkiye kimlik, Bulgaria EGN, Romania CNP and Estonia
  isikukood), all with curated names in the app. Detection on the golden docx is
  unchanged: 75 findings (63 HIGH / 3 MEDIUM / 9 LOW).
