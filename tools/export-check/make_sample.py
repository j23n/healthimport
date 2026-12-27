#!/usr/bin/env python3
"""Writes a made-up Apple Health export, for testing the checker and the importer.

    python3 make_sample.py sample.zip           an export the importer handles fully
    python3 make_sample.py --gaps sample.zip    the same, with things it doesn't handle
    python3 make_sample.py --days 3650 big.zip  ten years, for speed

Every value is invented. The text "CANARY" stands where a real export holds
personal text, so a test can prove that share.txt never repeats it.
"""
import argparse
import math
import random
import zipfile
from datetime import datetime, timedelta

Q, C = "HKQuantityTypeIdentifier", "HKCategoryTypeIdentifier"
WATCH = 'sourceName="CANARY Watch" sourceVersion="26.0" device="&lt;&lt;HKDevice: 0x1&gt;, name:CANARY Watch, model:Watch&gt;"'
PHONE = 'sourceName="CANARY iPhone" sourceVersion="26.0" device="&lt;&lt;HKDevice: 0x2&gt;, name:CANARY iPhone, model:iPhone&gt;"'
DTD = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE HealthData [
<!-- HealthKit Export Version: %d -->
<!ELEMENT HealthData (ExportDate,Me,(Record|Workout)*)>
<!ATTLIST HealthData
  locale CDATA #REQUIRED
>
<!ELEMENT Record ((MetadataEntry)*)>
<!ATTLIST Record
  type CDATA #REQUIRED
  %s
>
%s]>
"""


def stamp(moment):
    return moment.strftime("%Y-%m-%d %H:%M:%S +0100")


def record(kind, start, minutes, value, unit=None, inside="", source=WATCH):
    unit = f' unit="{unit}"' if unit else ""
    end = stamp(start + timedelta(minutes=minutes))
    head = f'<Record type="{kind}" {source}{unit} creationDate="{end}" startDate="{stamp(start)}" endDate="{end}" value="{value}"'
    return f" {head}>{inside}</Record>\n" if inside else f" {head}/>\n"


def detail(key, value):
    return f'<MetadataEntry key="{key}" value="{value}"/>'


def blood_pressure(moment):
    parts = record(Q + "BloodPressureSystolic", moment, 0, 118, "mmHg") + record(Q + "BloodPressureDiastolic", moment, 0, 76, "mmHg")
    yield parts
    yield (f' <Correlation type="HKCorrelationTypeIdentifierBloodPressure" {WATCH} creationDate="{stamp(moment)}" '
           f'startDate="{stamp(moment)}" endDate="{stamp(moment)}">\n{parts} </Correlation>\n')


def workout_records(start):
    for minute in range(30):
        if minute in (15, 16):
            continue  # the pause
        moment = start + timedelta(minutes=minute)
        yield record(Q + "DistanceWalkingRunning", moment, 1, "0.17", "km")
        yield record(Q + "ActiveEnergyBurned", moment, 1, 11, "kcal")
    # The iPhone measured the same run.
    yield record(Q + "DistanceWalkingRunning", start, 30, 5, "km", source=PHONE)


def workout(start, number):
    end = start + timedelta(minutes=30)
    middle = stamp(start + timedelta(minutes=15))
    span = f'startDate="{stamp(start)}" endDate="{stamp(end)}"'
    return (f' <Workout workoutActivityType="HKWorkoutActivityTypeRunning" duration="30" durationUnit="min" {WATCH} creationDate="{stamp(end)}" {span}>'
            + detail("HKIndoorWorkout", 0) + detail("HKWeatherTemperature", "50 degF") + detail("HKAverageMETs", "8.5 kcal/hr·kg")
            + f'<WorkoutEvent type="HKWorkoutEventTypeSegment" date="{stamp(start)}" duration="8" durationUnit="min"/>'
            + f'<WorkoutEvent type="HKWorkoutEventTypeLap" date="{stamp(start)}" duration="30.01" durationUnit="min"/>'
            + f'<WorkoutEvent type="HKWorkoutEventTypePause" date="{middle}"/>'
            + f'<WorkoutEvent type="HKWorkoutEventTypeResume" date="{stamp(start + timedelta(minutes=17))}"/>'
            + f'<WorkoutActivity uuid="1" startDate="{stamp(start)}" endDate="{middle}" duration="15" durationUnit="min"/>'
            + f'<WorkoutActivity uuid="2" startDate="{middle}" endDate="{stamp(end)}" duration="13" durationUnit="min"/>'
            + f'<WorkoutStatistics type="{Q}DistanceWalkingRunning" {span} sum="4.76" unit="km"/>'
            + f'<WorkoutStatistics type="{Q}ActiveEnergyBurned" {span} sum="308" unit="kcal"/>'
            + f'<WorkoutRoute {WATCH} creationDate="{stamp(end)}" {span}><FileReference path="/workout-routes/route_{number}.gpx"/></WorkoutRoute></Workout>\n')


def route(start):
    start -= timedelta(hours=1)  # routes are in UTC, and the rest is an hour ahead
    points = "".join(
        f'<trkpt lon="{10 + math.cos(i / 50) / 100:.6f}" lat="{50 + math.sin(i / 50) / 100:.6f}"><ele>40</ele>'
        f"<time>{(start + timedelta(seconds=i)).strftime('%Y-%m-%dT%H:%M:%SZ')}</time>"
        "<extensions><speed>2.8</speed><course>90</course><hAcc>2</hAcc><vAcc>2</vAcc></extensions></trkpt>\n" for i in range(300))
    return ('<?xml version="1.0" encoding="UTF-8"?>\n<gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1">'
            f"<metadata><time>2026-01-01T00:00:00Z</time></metadata><trk><name>CANARY Route</name><trkseg>{points}</trkseg></trk></gpx>")


def hearing_test(start):
    points = "".join(
        f'<SensitivityPoint frequencyValue="{tone}" frequencyUnit="Hz" leftEarValue="{10 + number}" leftEarUnit="dBHL" leftEarMasked="0" leftEarClampingRangeLowerBound="-10"'
        f' leftEarClampingRangeUpperBound="85" rightEarValue="{5 + number}" rightEarUnit="dBHL"/>' for number, tone in enumerate((250, 500, 1000, 2000, 4000, 8000)))
    return (f' <Audiogram type="HKDataTypeIdentifierAudiogram" {PHONE} creationDate="{stamp(start + timedelta(minutes=5))}" startDate="{stamp(start)}" '
            f'endDate="{stamp(start + timedelta(minutes=5))}">{points}</Audiogram>\n')


def prescriptions(day):
    lens = 'sphere="-1.25" sphereUnit="D" cylinder="-0.5" cylinderUnit="D" axis="155" axisUnit="deg"'
    dates = f'dateIssued="{stamp(day)}" expirationDate="{stamp(day + timedelta(days=700))}"'
    yield (f' <VisionPrescription type="HKVisionPrescriptionTypeGlasses" {dates}><RightEye {lens} vertex="14" vertexUnit="mm" prismAmount="0.25" prismAmountUnit="pD" '
           f'prismAngle="15" prismAngleUnit="deg" farPD="31" farPDUnit="mm" nearPD="29" nearPDUnit="mm"/><LeftEye {lens}/></VisionPrescription>\n')
    fit = 'baseCurve="8.6" baseCurveUnit="mm" diameter="14.2" diameterUnit="mm"'
    yield f' <VisionPrescription type="HKVisionPrescriptionTypeContacts" {dates} brand="CANARY Lens"><RightEye {lens} {fit}/><LeftEye {lens} {fit}/></VisionPrescription>\n'


def gaps(start):
    yield record(Q + "MadeUpFutureMeasure", start, 1, "3", "count")
    yield record("CANARY type with 1980-01-01", start, 1, "3", "count")
    yield record(C + "SleepAnalysis", start, 1, "HKCategoryValueSleepAnalysisMadeUpStage")
    yield record(C + "SleepAnalysis", start, 1, "CANARY value")
    yield record(C + "Pregnancy", start, 1, "HKCategoryValuePregnancyMadeUp")
    yield record(Q + "BodyMass", start, 0, "CANARY 80,5", "kg")
    yield record(Q + "BodyMass", start, 0, "80.5", "furlongs")
    yield record(Q + "BodyMass", start, 0, "80.5", "CANARY 7 unit")
    yield record(Q + "HeartRate", start, -5, "60", "count/min")
    yield record(Q + "HeartRate", start, 0, "60", "count/min", detail("HKMadeUpDetail", "CANARY") + detail("HK CANARY key", "x") + detail("HKWasUserEntered", "CANARY"))
    yield record(Q + "HeartRate", start, 0, "60", "count/min").replace('startDate="', 'startDate="CANARY ')
    yield f' <StateOfMindMadeUp {WATCH} label="CANARY"><Note text="CANARY"/></StateOfMindMadeUp>\n'
    yield f' <Workout workoutActivityType="HKWorkoutActivityTypeMadeUpSport" {WATCH} startDate="{stamp(start)}" endDate="{stamp(start)}" madeUp="CANARY"><WorkoutEvent type="CANARY" date="{stamp(start)}"/></Workout>\n'
    yield record(Q + "StepCount", start, 1, "12", "count", detail("CANARY\x0b&#11;", "x"))


def write(path, days=30, with_gaps=False, seed=1):
    rng = random.Random(seed)
    first = datetime(2026, 1, 1)
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as archive:
        with archive.open("apple_health_export/export.xml", "w", force_zip64=True) as raw:
            def put(text):
                raw.write(text.encode())
            put(DTD % ((99, "madeUpAttribute CDATA #IMPLIED", "<!ELEMENT MadeUpDeclared EMPTY>\n") if with_gaps else (14, "unit CDATA #IMPLIED", "")))
            put(f'<HealthData locale="en_DE">\n <ExportDate value="{stamp(first + timedelta(days=days))}"/>\n')
            put(' <Me HKCharacteristicTypeIdentifierDateOfBirth="CANARY" HKCharacteristicTypeIdentifierBiologicalSex="CANARY"/>\n')
            for day in range(days):
                start = first + timedelta(days=day)
                for minute in range(0, 1440, 5):
                    put(record(Q + "HeartRate", start + timedelta(minutes=minute), 0, rng.randint(50, 150), "count/min", detail("HKMetadataKeyHeartRateMotionContext", 1)))
                for hour in range(24):
                    put(record(Q + "StepCount", start + timedelta(hours=hour), 50, rng.randint(1, 900), "count"))
                    # The iPhone counts 10 minutes on its own, and 20 that the Watch counts too.
                    put(record(Q + "StepCount", start + timedelta(hours=hour, minutes=30), 30, 300, "count", source=PHONE))
                put(record(Q + "OxygenSaturation", start, 0, "0.97", "%", detail("com.example.CANARY", "CANARY")))
                put(record(Q + "BloodGlucose", start, 0, "5.5", "mmol&lt;180.1558800000541&gt;/L"))
                put(record(Q + "TimeInDaylight", start + timedelta(hours=12), 5, 5, "min", detail("HKMetadataKeyAverageLightIntensity", "1500.5 lx")))
                put(record(Q + "VO2Max", start, 0, "44", "mL/min·kg"))
                put(record(C + "SleepAnalysis", start, 400, "HKCategoryValueSleepAnalysisAsleepCore", None, detail("HKTimeZone", "CANARY/Zone")))
                put(record(C + "Pregnancy", start, 0, "HKCategoryValueNotApplicable"))
                for part in blood_pressure(start):
                    put(part)
                if day % 7 == 0:
                    for part in workout_records(start + timedelta(hours=18)):
                        put(part)
                    put(workout(start + timedelta(hours=18), day))
                put(f' <ActivitySummary dateComponents="{start:%Y-%m-%d}" activeEnergyBurned="400" activeEnergyBurnedUnit="kcal"/>\n')
            put(hearing_test(first + timedelta(hours=20)))
            for part in prescriptions(first + timedelta(hours=9)):
                put(part)
            if with_gaps:
                for part in gaps(first):
                    put(part)
            put("</HealthData>\n")
        for day in range(0, days, 7):
            archive.writestr(f"apple_health_export/workout-routes/route_{day}.gpx", route(first + timedelta(days=day, hours=18)))
        archive.writestr("apple_health_export/export_cda.xml", '<?xml version="1.0"?><ClinicalDocument>CANARY</ClinicalDocument>')
        archive.writestr("apple_health_export/electrocardiograms/ecg_CANARY.csv", "Name,CANARY\n")
        if with_gaps:
            archive.writestr("apple_health_export/CANARY/CANARY.CANARY", "CANARY")
            archive.writestr("apple_health_export/workout-routes/route_CANARY.gpx", '<gpx><CANARY/></gpx>'.replace("CANARY", "madeUp"))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Writes a made-up Apple Health export.")
    parser.add_argument("path")
    parser.add_argument("--days", type=int, default=30)
    parser.add_argument("--gaps", action="store_true", help="add things the importer does not handle")
    options = parser.parse_args()
    write(options.path, options.days, options.gaps)
