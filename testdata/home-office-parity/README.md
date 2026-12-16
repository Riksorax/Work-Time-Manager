# Gemeinsame Home-Office-Testfälle (#537)

`cases.json` belegt, dass `GET /api/reports/home-office/{year}` (Backend, `HomeOfficeCalculator`) genau so zählt wie die
frühere Mobile-Rechnung (`calculateHomeOfficeStats`, seit #598 entfernt; Jahres- und Monatswerte wie der Home-Office-PDF-Export).

| Plattform | Test | Eingebunden über |
|---|---|---|
| Backend | `server/tests/WorkTimeManager.Api.Tests/AnalyticsParityTests.cs` (`HomeOfficeParityTests`) | Link im Test-`csproj` |
| Mobile | `mobile/test/data/repositories/analytics_backend_parity_tz_test.dart` | liest die Datei aus der Repo-Wurzel |

Format: `{ name, description, year, entries[], expected }`, `expected` = `HomeOfficeReportDto`. Mobile schickt `expected`
durch die echte Lesegrenze (`ApiClient`, `AnalyticsRepository`) und prüft Jahreswerte, `months` und `homeOfficeDates`.
Erwartete Werte erzeugt das Backend wie in `../insights-parity/README.md` beschrieben.
