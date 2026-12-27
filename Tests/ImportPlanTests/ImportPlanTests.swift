import Coverage
import Foundation
import HealthExport
import TestExports
import Testing
@testable import ImportPlan

@Suite struct ImportPlanTests {
    private func decide(_ entries: String) throws -> [ImportPlan.Decision] {
        let file = try TestExport(entries)
        var decisions = try ImportPlan(export: HealthExport(url: file.url), coverage: .bundled()).decisions()
        var all: [ImportPlan.Decision] = []
        while let next = try decisions.next() { all.append(next.decision) }
        return all
    }

    private func restored(_ decisions: [ImportPlan.Decision]) -> [PlannedRecord] {
        decisions.flatMap { decision -> [PlannedRecord] in
            guard case .restore(let items) = decision else { return [] }
            return items.compactMap { if case .record(let record) = $0 { record } else { nil } }
        }
    }

    /// The times are minutes after noon.
    private func entry(
        type: String = "HKQuantityTypeIdentifierStepCount", source: String = "Watch", _ start: Int, _ end: Int, _ value: String, unit: String? = "count",
        zone: String = "12:%02d:00 +0000", inside: String = ""
    ) -> String {
        func time(_ minute: Int) -> String { "2026-01-01 " + zone.replacingOccurrences(of: "%02d", with: minute < 10 ? "0\(minute)" : "\(minute)") }
        let unit = unit.map { " unit=\"\($0)\"" } ?? ""
        return """
        <Record type="\(type)" sourceName="\(source)" device="&lt;&lt;HKDevice: 0x\(Int.random(in: 1...999))&gt;, name:x, model:\(source)&gt;"\(unit) \
        creationDate="\(time(end))" startDate="\(time(start))" endDate="\(time(end))" value="\(value)">\(inside)</Record>
        """
    }

    private func minutes(_ records: [PlannedRecord]) -> [ClosedRange<Int>] {
        let noon = 1_767_268_800.0
        return records.map { Int(($0.start.timeIntervalSince1970 - noon) / 60)...Int(($0.end.timeIntervalSince1970 - noon) / 60) }
    }

    // MARK: Overlaps

    @Test func theWatchWinsAndTheRestOfTheIPhoneStays() throws {
        let decisions = try decide(
            entry(source: "iPhone", 0, 30, "300") + entry(source: "iPhone", 12, 18, "60") + entry(source: "iPhone", 40, 50, "7") + entry(10, 20, "90")
        )
        #expect(decisions[1] == .leaveOut(.overlapped))
        let kept = restored(decisions)
        #expect(minutes(kept) == [0...10, 20...30, 40...50, 10...20])
        #expect(kept.map(\.value) == [100, 100, 7, 90].map { .quantity($0, unit: "count") })
        #expect(Set(kept.map(\.identifier)).count == 4)
        #expect(kept[0].details[OriginKey.fullValue] == .quantity(300, unit: "count"))
        #expect(kept[2].details[OriginKey.fullValue] == nil)
    }

    @Test func theIPhoneWinsOverAppsAndTheOneWithMoreRecordsOverOthers() throws {
        let kept = restored(try decide(
            entry(source: "Small", 0, 10, "1") + entry(source: "Large", 0, 10, "2") + entry(source: "Large", 20, 30, "3") + entry(source: "iPhone", 0, 5, "4")
        ))
        #expect(minutes(kept) == [5...10, 20...30, 0...5])
    }

    @Test func neighborsAndMomentsDoNotOverlap() throws {
        let decisions = try decide(
            entry(10, 20, "1") + entry(source: "iPhone", 0, 10, "1") + entry(source: "iPhone", 20, 20, "1") + entry(source: "iPhone", 10, 10, "1")
        )
        #expect(decisions[3] == .leaveOut(.overlapped))
        #expect(minutes(restored(decisions)) == [10...20, 0...10, 20...20])
    }

    @Test func whatWasTypedInStaysAndHidesNothing() throws {
        let entered = #"<MetadataEntry key="HKWasUserEntered" value="1"/>"#
        let kept = restored(try decide(
            entry(0, 10, "1", inside: entered) + entry(20, 30, "1") + entry(source: "iPhone", 0, 10, "1") + entry(source: "iPhone", 20, 30, "1", inside: entered)
        ))
        #expect(minutes(kept) == [0...10, 20...30, 0...10, 20...30])
    }

    @Test func otherTypesKeepEveryRecord() throws {
        let type = "HKQuantityTypeIdentifierHeartRate"
        #expect(restored(try decide(entry(type: type, 0, 10, "60", unit: "count/min") + entry(type: type, source: "iPhone", 0, 10, "61", unit: "count/min"))).count == 2)
    }

    // MARK: Identifiers

    @Test func anIdentifierDependsOnTheRecordAndNotOnTheExport() throws {
        let type = "HKQuantityTypeIdentifierHeartRate"
        let kept = restored(try decide(
            entry(type: type, 0, 10, "5") + entry(type: type, 0, 10, "5", zone: "14:%02d:00 +0200") + entry(type: type, 0, 10, "6")
                + entry(type: type, source: "Watch 2", 0, 10, "5")
        ))
        #expect(kept[0].identifier == kept[1].identifier, "Another time zone and device address")
        #expect(kept[0].identifier != kept[2].identifier, "Another value")
        #expect(kept[0].identifier != kept[3].identifier, "Another source")
        #expect(kept[0].identifier.count == 16)
        let element = Element(name: "Record", attributes: [.init(name: "type", value: "a"), .init(name: "startDate", value: "2026-01-01 12:00:00 +0000")])
        #expect(Fingerprint(element).text == "17a2175d4908fb7c", "A change here makes every earlier import count as new")
    }

    // MARK: Groups

    @Test func groupPartsAreRestoredOnce() throws {
        let parts = entry(type: "HKQuantityTypeIdentifierBloodPressureSystolic", 0, 0, "118", unit: "mmHg")
            + entry(type: "HKQuantityTypeIdentifierBloodPressureDiastolic", 0, 0, "76", unit: "mmHg")
        let single = entry(type: "HKQuantityTypeIdentifierBloodPressureSystolic", 1, 1, "118", unit: "mmHg")
        let decisions = try decide(parts + parts + single + """
        <Correlation type="HKCorrelationTypeIdentifierBloodPressure" sourceName="Cuff" startDate="2026-01-01 12:00:00 +0000" endDate="2026-01-01 12:00:00 +0000">\(parts)</Correlation>
        """)
        #expect(decisions[0...1] == [.restoreInGroup, .restoreInGroup])
        #expect(restored(Array(decisions[2...4])).count == 3, "A second copy and another reading are records of their own")
        guard case .restore(let items) = decisions[5], case .group(let group)? = items.first else {
            Issue.record("No group")
            return
        }
        #expect(group.parts.map(\.value) == [.quantity(118, unit: "mmHg"), .quantity(76, unit: "mmHg")])
    }

    @Test func thePartsOfAGroupThatCannotBeRestoredStandForThemselves() throws {
        let good = entry(type: "HKQuantityTypeIdentifierDietaryProtein", 0, 0, "20", unit: "g")
        for bad in [entry(type: "HKQuantityTypeIdentifierDietaryNew", 0, 0, "1", unit: "g"), entry(type: "HKQuantityTypeIdentifierDietaryIron", 0, 0, "x", unit: "mg")] {
            let decisions = try decide(good + bad + """
            <Correlation type="HKCorrelationTypeIdentifierFood" startDate="2026-01-01 12:00:00 +0000" endDate="2026-01-01 12:00:00 +0000">\(good)\(bad)</Correlation>
            """)
            #expect(restored(decisions).map(\.type) == ["HKQuantityTypeIdentifierDietaryProtein"])
            #expect(!decisions.contains(.restoreInGroup))
        }
    }

    // MARK: Values and details

    @Test func whatCannotBeRestoredSaysWhy() throws {
        #expect(try decide(
            entry(type: "HKQuantityTypeIdentifierAppleExerciseTime", 0, 1, "1", unit: "min")
                + entry(type: "HKQuantityTypeIdentifierNew", 0, 1, "1") + entry(0, 1, "8,5") + entry(0, 1, "nan") + entry(5, 1, "1") + entry(0, 1, "1", unit: nil)
                + entry(type: "HKCategoryTypeIdentifierSleepAnalysis", 0, 1, "HKCategoryValueSleepAnalysisNew", unit: nil) + "<ActivitySummary/><StateOfMind/>"
        ) == [.closedToApps, .unknownType, .unreadable, .unreadable, .unreadable, .unreadable, .unreadable, .closedToApps, .unknownType].map { .leaveOut($0) })
    }

    @Test func aTimeZoneNobodyKnowsIsLeftOut() throws {
        let kept = restored(try decide(entry(0, 1, "1", inside: #"<MetadataEntry key="HKTimeZone" value="Made/Up"/>"#)))
        #expect(kept.count == 1)
        #expect(kept.first?.details["HKTimeZone"] == nil)
    }

    @Test func aCategoryGetsHealthKitsNumber() throws {
        let kept = restored(try decide(entry(type: "HKCategoryTypeIdentifierSleepAnalysis", 0, 1, "HKCategoryValueSleepAnalysisAsleepREM", unit: nil)))
        #expect(kept.first?.value == .category(5))
    }

    @Test func detailsGetTheirKindAndTheirOrigin() throws {
        let entries: KeyValuePairs = [
            "HKMetadataKeyHeartRateMotionContext": "1", "HKWeatherTemperature": "50 degF", "HKIndoorWorkout": "0", "HKTimeZone": "Europe/Berlin",
            "HKDateOfEarliestDataUsedForEstimate": "1970-01-01 00:00:10 +0000", "HKMetadataKeySyncIdentifier": "theirs", "HKMetadataKeySyncVersion": "3",
            "HKSwimmingStrokeStyle": "99", "HKUnheardOf": "1", "_HKPrivate": "1", "com.example.note": "hello",
        ]
        let inside = entries.map { "<MetadataEntry key=\"\($0)\" value=\"\($1)\"/>" }.joined()
        let record = try #require(restored(try decide(entry(0, 1, "1", inside: inside))).first)
        #expect(record.details == [
            "HKMetadataKeyHeartRateMotionContext": .integer(1), "HKWeatherTemperature": .quantity(50, unit: "degF"), "HKIndoorWorkout": .boolean(false),
            "HKTimeZone": .text("Europe/Berlin"), "HKDateOfEarliestDataUsedForEstimate": .date(Date(timeIntervalSince1970: 10)), "com.example.note": .text("hello"),
            OriginKey.source: .text("Watch"), OriginKey.creationDate: .date(Date(timeIntervalSince1970: 1_767_268_860)),
        ])
        #expect(record.device?.model == "Watch")
    }

    @Test func theSummaryAddsUp() throws {
        let file = try TestExport(entry(source: "iPhone", 0, 30, "300") + entry(source: "iPhone", 10, 20, "100") + entry(10, 20, "90"))
        let steps = try #require(try Summary(ImportPlan(export: HealthExport(url: file.url), coverage: .bundled())).types["HKQuantityTypeIdentifierStepCount"])
        #expect(steps.found == 3)
        #expect(steps.restored == 2)
        #expect(steps.trimmed == 1)
        #expect(steps.leftOut == ["overlapped": 1])
        #expect(steps.total == ["count": 490])
        #expect(steps.restoredTotal == ["count": 290])
    }

    @Test func theOverlapCheckComparesDaysWithTheRing() throws {
        func energy(_ source: String, _ value: String) -> String { entry(type: "HKQuantityTypeIdentifierActiveEnergyBurned", source: source, 0, 10, value, unit: "kcal") }
        func ring(_ day: String, _ value: String, _ unit: String = "kcal") -> String {
            "<ActivitySummary dateComponents=\"\(day)\" activeEnergyBurned=\"\(value)\" activeEnergyBurnedUnit=\"\(unit)\"/>"
        }
        let entries = energy("Watch", "102") + energy("iPhone", "98") + ring("2026-01-02", "300") + ring("2026-01-03", "0")
        for summary in [ring("2026-01-01", "100"), ring("2026-01-01", "418.4", "kJ")] {
            let file = try TestExport(entries + summary)
            let check = try OverlapCheck(ImportPlan(export: HealthExport(url: file.url), coverage: .bundled()))
            #expect(check.days == 1, "Days without records or energy don't count")
            #expect(abs(check.restored.median - 0.02) < 0.0001)
            #expect(check.restored.within5Percent == 1)
            #expect(abs(check.restored.overall - 0.02) < 0.0001)
            #expect(check.everything.within10Percent == 0)
            #expect(abs(check.everything.median - 1) < 0.0001)
        }
    }

    @Test func theOverlapCheckFindsMonthsInAnotherTimeZone() throws {
        // Each day has its energy at 20:00 where the person was, which is 5:00 on the next day in the export.
        var entries = ""
        for day in 1...20 {
            let next = String(format: "2026-01-%02d", day + 1), energy = 200 + day * 37 % 300
            entries += """
            <Record type="HKQuantityTypeIdentifierActiveEnergyBurned" sourceName="Watch" unit="kcal" startDate="\(next) 05:00:00 +0900" \
            endDate="\(next) 05:20:00 +0900" value="\(energy)"/>
            <ActivitySummary dateComponents="\(String(format: "2026-01-%02d", day))" activeEnergyBurned="\(energy)" activeEnergyBurnedUnit="kcal"/>
            """
        }
        // A day whose ring counted something that the records don't have.
        entries += """
        <Record type="HKQuantityTypeIdentifierActiveEnergyBurned" sourceName="Watch" unit="kcal" startDate="2026-03-01 12:00:00 +0900" \
        endDate="2026-03-01 12:20:00 +0900" value="100"/>
        <ActivitySummary dateComponents="2026-03-01" activeEnergyBurned="300" activeEnergyBurnedUnit="kcal"/>
        """
        let file = try TestExport(entries)
        let check = try OverlapCheck(ImportPlan(export: HealthExport(url: file.url), coverage: .bundled()))
        #expect(check.restored.within10Percent < 0.5)
        #expect(check.movedMonths == 1)
        #expect(check.days == 20, "The first day has no records on its own date")
        #expect(abs(check.shifted.within2Percent - 0.95) < 0.0001)
        #expect(abs(check.offDays.less - 0.05) < 0.0001)
        #expect(check.offDays.oneSource == check.offDays.less)
        #expect(check.offDays.more == 0)
    }

    // MARK: Workouts

    private func workout(_ attributes: String, _ inside: String = "") -> String {
        """
        <Workout workoutActivityType="HKWorkoutActivityTypeRunning" sourceName="Watch" \(attributes) startDate="2026-01-01 12:00:00 +0000" \
        endDate="2026-01-01 12:30:00 +0000">\(inside)</Workout>
        """
    }

    private func workouts(_ decisions: [ImportPlan.Decision]) -> [PlannedWorkout] {
        decisions.flatMap { decision -> [PlannedWorkout] in
            guard case .restore(let items) = decision else { return [] }
            return items.compactMap { if case .workout(let workout) = $0 { workout } else { nil } }
        }
    }

    @Test func aWorkoutKeepsItsPausesTotalsAndRoute() throws {
        let start = Date(timeIntervalSince1970: 1_767_268_800)
        let planned = try #require(workouts(try decide(workout(#"duration="25" durationUnit="min""#, """
            <MetadataEntry key="HKIndoorWorkout" value="0"/>
            <WorkoutEvent type="HKWorkoutEventTypePause" date="2026-01-01 12:10:00 +0000"/>
            <WorkoutEvent type="HKWorkoutEventTypeResume" date="2026-01-01 12:15:00 +0000"/>
            <WorkoutEvent type="HKWorkoutEventTypeSegment" date="2026-01-01 12:20:00 +0000" duration="10.01" durationUnit="min"/>
            <WorkoutEvent type="HKWorkoutEventTypeLap" date="2026-01-01 13:20:00 +0000" duration="1" durationUnit="min"/>
            <WorkoutActivity uuid="A" startDate="2026-01-01 12:00:00 +0000" endDate="2026-01-01 12:30:00 +0000"/>
            <WorkoutStatistics type="HKQuantityTypeIdentifierDistanceWalkingRunning" startDate="x" endDate="x" sum="5.1" unit="km"/>
            <WorkoutStatistics type="HKQuantityTypeIdentifierRunningPower" startDate="x" endDate="x" average="200" unit="W"/>
            <WorkoutRoute sourceName="Watch"><FileReference path="/workout-routes/a.gpx"/></WorkoutRoute>
            """))).first)
        #expect(planned.activityType == 37)
        #expect(planned.events.map(\.kind) == [1, 2, 7], "The lap lies outside")
        #expect(planned.events.last?.end == start.addingTimeInterval(1800))
        #expect(planned.activities.isEmpty)
        #expect(planned.totals == [.init(type: "HKQuantityTypeIdentifierDistanceWalkingRunning", value: 5.1, unit: "km")])
        #expect(planned.measurements == [
            .init(type: "HKQuantityTypeIdentifierHeartRate", isSettled: false), .init(type: "HKQuantityTypeIdentifierRunningPower", isSettled: false),
            .init(type: "HKQuantityTypeIdentifierActiveEnergyBurned", isSettled: true), .init(type: "HKQuantityTypeIdentifierBasalEnergyBurned", isSettled: true),
            .init(type: "HKQuantityTypeIdentifierDistanceWalkingRunning", isSettled: true),
        ])
        #expect(planned.routes.map(\.path) == ["/workout-routes/a.gpx"])
        #expect(planned.details["HKIndoorWorkout"] == .boolean(false))
        #expect(planned.details[OriginKey.duration] == .quantity(1500, unit: "s"))
        #expect(planned.details[OriginKey.statistics] == .text("HKQuantityTypeIdentifierDistanceWalkingRunning 5.1 km; HKQuantityTypeIdentifierRunningPower 200 W"))
    }

    @Test func anOldWorkoutHasItsTotalsInAttributes() throws {
        let planned = workouts(try decide(workout(#"totalDistance="5" totalDistanceUnit="km" totalEnergyBurned="0" totalEnergyBurnedUnit="kcal""#)
            .replacingOccurrences(of: "TypeRunning", with: "TypeCycling")))
        #expect(planned.first?.totals == [.init(type: "HKQuantityTypeIdentifierDistanceCycling", value: 5, unit: "km")])
    }

    @Test func aWorkoutWithSeveralSportsKeepsThem() throws {
        let planned = workouts(try decide(workout("", """
            <WorkoutActivity uuid="A" startDate="2026-01-01 12:00:00 +0000" endDate="2026-01-01 12:10:00 +0000"/>
            <WorkoutActivity uuid="B" workoutActivityType="HKWorkoutActivityTypeCycling" startDate="2026-01-01 12:10:00 +0000" duration="5" durationUnit="min"/>
            """)))
        #expect(planned.first?.activities.map(\.activityType) == [37, 13])
        #expect(planned.first?.activities.last?.end == Date(timeIntervalSince1970: 1_767_268_800 + 900))
    }

    @Test func theSummaryCountsWorkoutsWhoseDistanceHasNoRecords() throws {
        let distance = #"totalDistance="5" totalDistanceUnit="km""#
        for (minutes, expected) in [((10, 20), 0), ((40, 50), 1)] {
            let file = try TestExport(entry(type: "HKQuantityTypeIdentifierDistanceWalkingRunning", source: "iPhone", minutes.0, minutes.1, "1", unit: "km") + workout(distance))
            let summary = try Summary(ImportPlan(export: HealthExport(url: file.url), coverage: .bundled()))
            #expect(summary.types["Workout"]?.withoutRecords == expected)
        }
    }

    // MARK: Hearing and vision

    private let testTime = #"startDate="2026-01-01 12:00:00 +0000" endDate="2026-01-01 12:05:00 +0000""#

    @Test func aHearingTestKeepsEveryTone() throws {
        let points = #"<SensitivityPoint frequencyValue="500" frequencyUnit="Hz" leftEarValue="12.5" leftEarUnit="dBHL" leftEarMasked="1" leftEarClampingRangeLowerBound="-10"/>"#
            + #"<SensitivityPoint frequencyValue="1000" frequencyUnit="Hz" rightEarValue="20" rightEarUnit="dBHL"/>"#
        let decisions = try decide(#"<Audiogram type="HKDataTypeIdentifierAudiogram" sourceName="iPhone" \#(testTime)>\#(points)</Audiogram>"#)
        guard case .restore(let items)? = decisions.first, case .hearingTest(let test)? = items.first else { throw Missing() }
        #expect(test.points == [
            .init(frequency: Amount(value: 500, unit: "Hz"), left: .init(sensitivity: Amount(value: 12.5, unit: "dBHL"), isMasked: true, lowestLevel: -10, highestLevel: nil), right: nil),
            .init(frequency: Amount(value: 1000, unit: "Hz"), left: nil, right: .init(sensitivity: Amount(value: 20, unit: "dBHL"), isMasked: false, lowestLevel: nil, highestLevel: nil)),
        ])
        #expect(test.end.timeIntervalSince(test.start) == 300)
        #expect(test.details[OriginKey.source] == .text("iPhone"))
    }

    @Test(arguments: ["", #"<SensitivityPoint frequencyValue="500" frequencyUnit="Hz"/>"#, #"<SensitivityPoint frequencyValue="500" frequencyUnit="Hz" leftEarValue="x" leftEarUnit="dBHL"/>"#])
    func aHearingTestWithoutItsNumbersIsLeftOut(points: String) throws {
        #expect(try decide("<Audiogram \(testTime)>\(points)</Audiogram>") == [.leaveOut(.unreadable)])
    }

    private func prescription(_ attributes: String, _ inside: String) throws -> PlannedPrescription? {
        let decisions = try decide("<VisionPrescription \(attributes)>\(inside)</VisionPrescription>")
        guard case .restore(let items)? = decisions.first, case .prescription(let prescription)? = items.first else { return nil }
        return prescription
    }

    @Test func aPrescriptionKnowsGlassesFromContacts() throws {
        let sphere = #"sphere="-1.25" sphereUnit="D""#
        let glasses = try #require(try prescription(#"type="1" dateIssued="2026-01-01 12:00:00 +0000""#, "<RightEye \(sphere) farPD=\"31\" farPDUnit=\"mm\"/><LeftEye/>"))
        #expect(glasses.kind == .glasses)
        #expect(glasses.right == [.sphere: Amount(value: -1.25, unit: "D"), .farPD: Amount(value: 31, unit: "mm")])
        #expect(glasses.left == nil)
        #expect(glasses.expires == nil)

        let contacts = try #require(try prescription(#"dateIssued="2026-01-01" expirationDate="2027-01-01" brand="Lens""#, "<LeftEye \(sphere) diameter=\"14\" diameterUnit=\"mm\"/>"))
        #expect(contacts.kind == .contacts(brand: "Lens"))
        #expect(contacts.issued == glasses.issued, "Noon of the day when there's no time")
        #expect(contacts.identifier != glasses.identifier)
        let other = try #require(try prescription(#"type="1" dateIssued="2026-01-01 12:00:00 +0000""#, #"<RightEye sphere="2" sphereUnit="D"/>"#))
        #expect(other.identifier != glasses.identifier, "Two prescriptions of the same day are two")
    }

    @Test(arguments: ["", "<RightEye/>", #"<RightEye cylinder="1" cylinderUnit="D"/>"#, #"<RightEye sphere="1"/>"#, #"<RightEye sphere="1" sphereUnit="D" prismAmount="1" prismAmountUnit="pD"/>"#])
    func aPrescriptionWithoutItsNumbersIsLeftOut(eyes: String) throws {
        #expect(try prescription(#"dateIssued="2026-01-01""#, eyes) == nil)
    }

    private struct Missing: Error {}

    // MARK: Choices

    @Test func thePersonCanLeaveOutAKindOrKeepEveryDevice() throws {
        let steps = entry(source: "Watch", 0, 10, "100") + entry(source: "iPhone", 0, 10, "90")
        let file = try TestExport(steps + entry(type: "HKQuantityTypeIdentifierHeartRate", 0, 0, "60", unit: "count/min") + workout("") + "<Audiogram/>")
        var plan = try ImportPlan(export: HealthExport(url: file.url), coverage: .bundled())
        let summary = try Summary(plan)
        #expect(summary.entries == 5)
        #expect(summary.years == 2026...2026)
        #expect(summary.groups(plan.choices).map(\.category) == [.activity, .heart, .workouts])
        #expect(summary.restored(plan.choices) == 3)
        #expect(summary.leftOut(for: .unreadable).map(\.type) == ["Audiogram"])

        plan.choices.keepsEveryDevice = true
        plan.choices.leftOut = [.heart]
        #expect(summary.restored(plan.choices) == 3)
        #expect(summary.restoredTypes(plan.choices) == ["HKQuantityTypeIdentifierStepCount", "Workout"])
        var decisions = try plan.decisions(), left: [ImportPlan.Decision] = [], restored = 0
        while let (_, decision) = try decisions.next() {
            if case .restore(let items) = decision {
                restored += 1
                if case .workout(let workout)? = items.first { #expect(!workout.measurements.contains { $0.isSettled }) }
            } else {
                left.append(decision)
            }
        }
        #expect(restored == 3)
        #expect(left == [.leaveOut(.notChosen), .leaveOut(.unreadable)])
    }

    @Test func aMonthHoldsWhatStartsInIt() throws {
        func steps(_ start: String, _ end: String, _ source: String = "Watch") -> String {
            #"<Record type="HKQuantityTypeIdentifierStepCount" sourceName="\#(source)" unit="count" startDate="\#(start) +0100" endDate="\#(end) +0100" value="60"/>"#
        }
        func run(_ start: String, _ end: String) -> String {
            #"<Workout workoutActivityType="HKWorkoutActivityTypeRunning" startDate="\#(start) +0100" endDate="\#(end) +0100"/>"#
        }
        let file = try TestExport(
            // Midnight here is still January in UTC.
            steps("2026-01-31 23:50:00", "2026-02-01 00:10:00") + steps("2026-02-01 00:00:00", "2026-02-01 00:20:00", "iPhone")
                + run("2026-01-31 23:50:00", "2026-02-01 00:10:00") + run("2026-02-28 12:00:00", "2026-02-28 13:00:00") + "<Audiogram/>"
        )
        var plan = try ImportPlan(export: HealthExport(url: file.url), coverage: .bundled())
        let overview = try Overview(plan), january = Month(year: 2026, month: 1), february = Month(year: 2026, month: 2)
        #expect(overview.everything.restored(plan.choices) == 4)
        #expect(overview.months(plan.choices).map(\.month) == [february, january])
        #expect(overview.months(plan.choices).map(\.restored) == [2, 1], "The run over midnight belongs to neither")

        let summary = overview[february]
        #expect(summary.entries == 5)
        #expect(summary.types["HKQuantityTypeIdentifierStepCount"]?.restoredTotal == ["count": 30], "The Watch still wins the time before 00:10")
        let midnight = Date(timeIntervalSince1970: 1_769_900_400)
        #expect(summary.starts == midnight...midnight.addingTimeInterval(600))
        #expect(overview[Month(year: 2025, month: 2)].restored(plan.choices) == 0)

        var all: Set<String> = [], decisions = try plan.decisions()
        while let (_, decision) = try decisions.next() { all.formUnion(identifiers(decision)) }
        plan.choices.month = february
        var chosen: [String] = []
        decisions = try plan.decisions()
        while let (_, decision) = try decisions.next() { chosen += identifiers(decision) }
        #expect(chosen.count == 2)
        #expect(all.isSuperset(of: chosen), "Importing everything later finds the same records")
    }

    private func identifiers(_ decision: ImportPlan.Decision) -> [String] {
        guard case .restore(let items) = decision else { return [] }
        return items.map { item in
            switch item {
            case .record(let record): record.identifier
            case .group(let group): group.identifier
            case .workout(let workout): workout.identifier
            case .hearingTest(let test): test.identifier
            case .prescription(let prescription): prescription.identifier
            }
        }
    }

    @Test(arguments: ["", "2026-1-01 ", "2026-13-01", "26-01-01 1", "2026-0a-01"])
    func aBrokenDateHasNoMonth(date: String) throws {
        let file = try TestExport(#"<Record type="HKQuantityTypeIdentifierStepCount" unit="count" startDate="\#(date)" endDate="\#(date)" value="1"/>"#)
        #expect(try Overview(ImportPlan(export: HealthExport(url: file.url), coverage: .bundled())).months(.init()).isEmpty)
    }

    @Test func shortenedRecordsCountAsOverlapped() throws {
        let file = try TestExport(entry(source: "Watch", 0, 10, "100") + entry(source: "iPhone", 0, 10, "90") + entry(source: "iPhone", 5, 20, "90") + entry(source: "iPhone", 30, 40, "90"))
        #expect(try Summary(ImportPlan(export: HealthExport(url: file.url), coverage: .bundled())).overlapped == 2)
    }

    @Test func readingCanBeStopped() throws {
        struct Stop: Error {}
        let file = try TestExport(entry(0, 10, "100"))
        #expect(throws: Stop.self) { try ImportPlan(export: HealthExport(url: file.url), coverage: .bundled()) { _ in throw Stop() } }
    }
}
