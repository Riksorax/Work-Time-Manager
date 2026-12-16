using System.Globalization;
using System.Runtime.CompilerServices;
using System.Text.Json;
using System.Text.Json.Nodes;
using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Domain;

namespace WorkTimeManager.Api.Tests;

/// <summary>
/// Gemeinsame Report-Testfälle (#535): liest <c>testdata/report-parity/cases.json</c> (Repo-Wurzel) und prüft jeden Fall
/// gegen <see cref="ReportCalculator"/>. Dieselbe Datei prüft das Web (<c>report-calculator.parity.tz.spec.ts</c>).
/// Die erwarteten Werte stammen aus dem Backend: <c>REPORT_PARITY_UPDATE=1</c> schreibt sie neu (siehe README im Ordner).
/// <c>totalOvertimeMs</c> des Monatsberichts ist seit #535 (Teil 1b) Teil der erwarteten Werte (= gespeicherter Saldo).
/// Seit #536 (Teil A2) zusätzlich der Gleitzeit-Saldo (<see cref="OvertimeBalanceCalculator"/>): Fälle mit <c>ledger</c> in
/// <c>cases</c> (<c>expected.balance</c>), reine Saldo-Fälle in <c>balanceCases</c> und die Umstellungsregel in
/// <c>activation</c>.
/// </summary>
public class ReportParityTests
{
    private static readonly JsonSerializerOptions Json = new(JsonSerializerDefaults.Web);
    private static readonly string CasesPath = Path.Combine(AppContext.BaseDirectory, "report-parity", "cases.json");

    public static TheoryData<string> CaseNames()
    {
        var data = new TheoryData<string>();
        foreach (var c in LoadCases(CasesPath)) data.Add(c["name"]!.GetValue<string>());
        return data;
    }

    public static TheoryData<string> BalanceCaseNames()
    {
        var data = new TheoryData<string>();
        foreach (var c in LoadSection(CasesPath, "balanceCases")) data.Add(c["name"]!.GetValue<string>());
        return data;
    }

    public static TheoryData<string> ActivationCaseNames()
    {
        var data = new TheoryData<string>();
        foreach (var c in LoadSection(CasesPath, "activation")) data.Add(c["name"]!.GetValue<string>());
        return data;
    }

    [Fact]
    public void Cases_AreLoaded_AndNamesUnique()
    {
        var names = LoadCases(CasesPath).Select(c => c["name"]!.GetValue<string>()).ToList();
        Assert.True(names.Count >= 15, $"Nur {names.Count} Fälle geladen aus {CasesPath}.");
        Assert.Equal(names.Count, names.Distinct().Count());

        var balance = LoadSection(CasesPath, "balanceCases").Select(c => c["name"]!.GetValue<string>()).ToList();
        var activation = LoadSection(CasesPath, "activation").Select(c => c["name"]!.GetValue<string>()).ToList();
        Assert.True(balance.Count >= 10, $"Nur {balance.Count} Saldo-Fälle.");
        Assert.True(activation.Count >= 5, $"Nur {activation.Count} Umstellungs-Fälle.");
        var all = names.Concat(balance).Concat(activation).ToList();
        Assert.Equal(all.Count, all.Distinct().Count());
        Assert.True(LoadCases(CasesPath).Count(c => c["ledger"] is not null) >= 5, "Zu wenige Berichtsfälle mit ledger.");
    }

    [Theory]
    [MemberData(nameof(CaseNames))]
    public void Case_MatchesReportCalculator(string name)
    {
        if (Environment.GetEnvironmentVariable("REPORT_PARITY_UPDATE") == "1") UpdateSourceFile();

        var testCase = LoadCases(CasesPath).Single(c => c["name"]!.GetValue<string>() == name);
        var expected = testCase["expected"]
            ?? throw new Xunit.Sdk.XunitException($"Fall '{name}' hat keine erwarteten Werte (REPORT_PARITY_UPDATE=1).");
        var actual = Compute(testCase);

        foreach (var report in new[] { "daily", "weekly", "monthly" })
        {
            var exp = expected[report]!.ToJsonString();
            var act = actual[report]!.ToJsonString();
            Assert.True(JsonNode.DeepEquals(expected[report], actual[report]),
                $"Fall '{name}', {report}:\n erwartet {exp}\n berechnet {act}");
        }

        // Saldo nur bei Fällen mit ledger (#536); ohne ledger darf es keinen erwarteten Saldo geben.
        AssertSame(name, "balance", expected["balance"], actual["balance"]);
    }

    [Theory]
    [MemberData(nameof(BalanceCaseNames))]
    public void BalanceCase_MatchesOvertimeBalanceCalculator(string name)
    {
        if (Environment.GetEnvironmentVariable("REPORT_PARITY_UPDATE") == "1") UpdateSourceFile();

        var testCase = LoadSection(CasesPath, "balanceCases").Single(c => c["name"]!.GetValue<string>() == name);
        Assert.NotNull(testCase["ledger"]);
        AssertSame(name, "balance", testCase["expected"]?["balance"], ComputeBalanceOnly(testCase)["balance"]);
    }

    [Theory]
    [MemberData(nameof(ActivationCaseNames))]
    public void ActivationCase_MatchesActivationRule(string name)
    {
        if (Environment.GetEnvironmentVariable("REPORT_PARITY_UPDATE") == "1") UpdateSourceFile();

        var testCase = LoadSection(CasesPath, "activation").Single(c => c["name"]!.GetValue<string>() == name);
        var actual = ComputeActivation(testCase);
        AssertSame(name, "activation", testCase["expected"], actual);

        // R1: Ist der Tag im alten Saldo enthalten, ändert die Umstellung die Zahl nicht (bis auf die Minutenrundung).
        if (actual["referenceDayIncluded"]!.GetValue<bool>())
        {
            var legacyMs = (testCase["legacyMinutes"]?.GetValue<long>() ?? 0) * 60_000;
            Assert.InRange(actual["balanceMs"]!.GetValue<long>(), legacyMs - 30_000, legacyMs + 30_000);
        }
    }

    private static void AssertSame(string name, string part, JsonNode? expected, JsonNode? actual)
    {
        if (expected is null && actual is null) return;
        if (expected is null)
            throw new Xunit.Sdk.XunitException($"Fall '{name}' hat kein erwartetes '{part}' (REPORT_PARITY_UPDATE=1).");
        Assert.True(JsonNode.DeepEquals(expected, actual),
            $"Fall '{name}', {part}:\n erwartet {expected.ToJsonString()}\n berechnet {actual?.ToJsonString() ?? "null"}");
    }

    /// <summary>Rechnet die drei Berichte eines Falls wie die Endpunkte (Monatseinträge für Tag/Monat, alle für die Woche).</summary>
    private static JsonObject Compute(JsonNode testCase)
    {
        var settings = testCase["settings"].Deserialize<SettingsDto>(Json)!;
        var entries = testCase["entries"].Deserialize<List<WorkEntryDto>>(Json)!;
        var refDate = DateOnly.ParseExact(testCase["referenceDate"]!.GetValue<string>(), "yyyy-MM-dd", CultureInfo.InvariantCulture);
        var stored = testCase["storedOvertimeMs"]?.GetValue<long>() ?? 0;
        var monthPrefix = refDate.ToString("yyyy-MM", CultureInfo.InvariantCulture);
        var monthEntries = entries.Where(e => e.Id.StartsWith(monthPrefix, StringComparison.Ordinal)).ToList();

        var daily = ReportCalculator.CalculateDailyStat(monthEntries, refDate, settings);
        var weekly = ReportCalculator.CalculateWeeklyReport(entries, refDate, settings);
        var monthly = JsonSerializer.SerializeToNode(
            ReportCalculator.CalculateMonthlyReport(monthEntries, refDate, settings, stored), Json)!.AsObject();

        var result = new JsonObject
        {
            ["daily"] = JsonSerializer.SerializeToNode(daily, Json),
            ["weekly"] = JsonSerializer.SerializeToNode(weekly, Json),
            ["monthly"] = monthly,
        };
        if (testCase["ledger"] is not null) result["balance"] = ComputeBalance(testCase, settings, entries, refDate);

        // Über Text normalisieren, damit Zahlen genauso vorliegen wie nach dem Einlesen der Datei.
        return JsonNode.Parse(result.ToJsonString())!.AsObject();
    }

    /// <summary>Nur der Saldo (Abschnitt <c>balanceCases</c>, #536).</summary>
    private static JsonObject ComputeBalanceOnly(JsonNode testCase)
    {
        var settings = testCase["settings"].Deserialize<SettingsDto>(Json)!;
        var entries = testCase["entries"].Deserialize<List<WorkEntryDto>>(Json)!;
        var refDate = ParseDay(testCase["referenceDate"]);
        return JsonNode.Parse(new JsonObject
        {
            ["balance"] = ComputeBalance(testCase, settings, entries, refDate),
        }.ToJsonString())!.AsObject();
    }

    /// <summary>
    /// Saldo wie der Endpunkt: alle Einträge des Falls, <c>ledger</c> im Format von <c>overtime/ledger</c>
    /// (Minuten), Einstellungen des Falls nur ohne Soll-Historie. Ausgabe = <c>OvertimeBalanceDto</c> ohne
    /// <c>mode</c>/<c>lastUpdated</c> (Plan 1.3), Kalendertage als <c>yyyy-MM-dd</c>.
    /// </summary>
    private static JsonObject ComputeBalance(
        JsonNode testCase, SettingsDto settings, IReadOnlyList<WorkEntryDto> entries, DateOnly refDate)
    {
        var r = OvertimeBalanceCalculator.Calculate(entries, ParseLedger(testCase["ledger"]!), refDate, settings);
        return new JsonObject
        {
            ["date"] = Day(r.Date),
            ["balanceMs"] = r.BalanceMs,
            ["referenceDayMs"] = r.ReferenceDayMs,
            ["startDate"] = Day(r.StartDate),
            ["startBalanceMs"] = r.StartBalanceMs,
            ["correctionsMs"] = r.CorrectionsMs,
            ["openEntryDates"] = new JsonArray(r.OpenEntryDates.Select(d => (JsonNode)Day(d)!).ToArray()),
            ["months"] = new JsonArray(r.Months.Select(m => (JsonNode)new JsonObject
            {
                ["month"] = m.Month,
                ["overtimeMs"] = m.OvertimeMs,
                ["correctionsMs"] = m.CorrectionsMs,
                ["endBalanceMs"] = m.EndBalanceMs,
            }).ToArray()),
        };
    }

    /// <summary>
    /// Umstellungsregel 2.4 (Abschnitt <c>activation</c>): Startwert und der Saldo am Umstellungstag mit diesem Startwert
    /// (<c>balanceMs</c>, ohne Korrekturen und Soll-Historie).
    /// </summary>
    private static JsonObject ComputeActivation(JsonNode testCase)
    {
        var settings = testCase["settings"].Deserialize<SettingsDto>(Json)!;
        var entries = testCase["entries"].Deserialize<List<WorkEntryDto>>(Json)!;
        var day = ParseDay(testCase["activationDate"]);
        var tz = TimeZoneInfo.FindSystemTimeZoneById(testCase["tz"]!.GetValue<string>());
        var legacyMinutes = testCase["legacyMinutes"]?.GetValue<int>();
        var lastUpdated = testCase["legacyLastUpdated"] is { } l
            ? DateTimeOffset.Parse(l.GetValue<string>(), CultureInfo.InvariantCulture)
            : (DateTimeOffset?)null;

        var a = OvertimeBalanceCalculator.Activate(entries, legacyMinutes, lastUpdated, day, tz, settings);
        var ledger = new OvertimeLedger(a.StartDate, a.StartMinutes * 60_000L, [], []);
        var balance = OvertimeBalanceCalculator.Calculate(entries, ledger, day, settings);
        return JsonNode.Parse(new JsonObject
        {
            ["startDate"] = Day(a.StartDate),
            ["startMinutes"] = a.StartMinutes,
            ["startAdjustmentMinutes"] = a.StartAdjustmentMinutes,
            ["referenceDayIncluded"] = a.ReferenceDayIncluded,
            ["balanceMs"] = balance.BalanceMs,
        }.ToJsonString())!.AsObject();
    }

    private static OvertimeLedger ParseLedger(JsonNode ledger) => new(
        ParseDay(ledger["startDate"]),
        ledger["startMinutes"]!.GetValue<long>() * 60_000L,
        (ledger["corrections"]?.AsArray() ?? [])
            .Select(c => new OvertimeCorrection(
                c!["id"]!.GetValue<string>(),
                ParseDay(c["date"]),
                c["minutes"]!.GetValue<long>() * 60_000L,
                c["note"]?.GetValue<string>()))
            .ToList(),
        (ledger["targetHistory"]?.AsArray() ?? [])
            .Select(t => new TargetPeriod(
                ParseDay(t!["from"]),
                t["weeklyTargetHours"]!.GetValue<double>(),
                t["workdays"]!.AsArray().Select(d => d!.GetValue<int>()).ToList()))
            .ToList());

    private static DateOnly ParseDay(JsonNode? node) =>
        DateOnly.ParseExact(node!.GetValue<string>(), "yyyy-MM-dd", CultureInfo.InvariantCulture);

    private static string Day(DateOnly d) => d.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);

    private static List<JsonNode> LoadCases(string path) => LoadSection(path, "cases");

    /// <summary>Abschnitt der Datei; fehlt er (ältere Datei), ist er leer.</summary>
    private static List<JsonNode> LoadSection(string path, string section) =>
        JsonNode.Parse(File.ReadAllText(path))![section]?.AsArray().Select(c => c!).ToList() ?? [];

    private static readonly object UpdateLock = new();
    private static bool _updated;

    /// <summary>Schreibt die erwarteten Werte aller Fälle aus dem Backend in die Quelldatei und in die Kopie im Ausgabeordner.</summary>
    private static void UpdateSourceFile([CallerFilePath] string thisFile = "")
    {
        lock (UpdateLock)
        {
            if (_updated) return;
            var source = Path.GetFullPath(Path.Combine(
                Path.GetDirectoryName(thisFile)!, "..", "..", "..", "testdata", "report-parity", "cases.json"));
            var root = JsonNode.Parse(File.ReadAllText(source))!;
            foreach (var c in root["cases"]!.AsArray())
            {
                c!.AsObject().Remove("expected");
                c.AsObject().Add("expected", Compute(c));
            }
            foreach (var c in root["balanceCases"]?.AsArray() ?? [])
            {
                c!.AsObject().Remove("expected");
                c.AsObject().Add("expected", ComputeBalanceOnly(c));
            }
            foreach (var c in root["activation"]?.AsArray() ?? [])
            {
                c!.AsObject().Remove("expected");
                c.AsObject().Add("expected", ComputeActivation(c));
            }
            var text = root.ToJsonString(new JsonSerializerOptions
            {
                WriteIndented = true,
                Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
            }) + "\n";
            File.WriteAllText(source, text);
            File.WriteAllText(CasesPath, text);
            _updated = true;
        }
    }
}
