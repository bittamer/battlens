import Foundation
import Testing
@testable import battlens

@Test
func rawDataCSVExporterIncludesAllStoredRecordTypes() {
    let csv = RawDataCSVExporter.render(
        samples: [
            BatterySample(
                timestamp: Date(timeIntervalSince1970: 1),
                level: 42.5,
                currentCapacity: 43,
                maxCapacity: 100,
                isCharging: true,
                powerSource: "AC, \"Power\"",
                timeRemainingMinutes: nil
            ),
            BatterySample(
                timestamp: Date(timeIntervalSince1970: 7),
                level: 94.77,
                currentCapacity: 5310,
                maxCapacity: 5603,
                isCharging: false,
                powerSource: "Battery Power",
                timeRemainingMinutes: 495,
                capacityUnit: "mAh"
            )
        ],
        awakeSpans: [
            AwakeSpan(
                start: Date(timeIntervalSince1970: 2),
                end: Date(timeIntervalSince1970: 3)
            )
        ],
        state: TrackerState(
            activeAwakeStart: Date(timeIntervalSince1970: 4),
            lastSampleAt: Date(timeIntervalSince1970: 5),
            sampleInterval: 300,
            trackerPID: 123,
            updatedAt: Date(timeIntervalSince1970: 6)
        )
    )

    let lines = csv.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

    #expect(lines.first == "record_type,timestamp,level_percent,current_capacity,max_capacity,is_charging,power_source,time_remaining_minutes,awake_start,awake_end,active_awake_start,last_sample_at,sample_interval_seconds,tracker_pid,state_updated_at,capacity_unit")
    #expect(lines[1] == "battery_sample,1970-01-01T00:00:01.000Z,42.5,43,100,true,\"AC, \"\"Power\"\"\",,,,,,,,,")
    #expect(lines[2] == "battery_sample,1970-01-01T00:00:07.000Z,94.77,5310,5603,false,Battery Power,495,,,,,,,,mAh")
    #expect(lines[3] == "awake_span,,,,,,,,1970-01-01T00:00:02.000Z,1970-01-01T00:00:03.000Z,,,,,,")
    #expect(lines[4] == "tracker_state,,,,,,,,,,1970-01-01T00:00:04.000Z,1970-01-01T00:00:05.000Z,300.0,123,1970-01-01T00:00:06.000Z,")
    #expect(lines.count == 6)
}
