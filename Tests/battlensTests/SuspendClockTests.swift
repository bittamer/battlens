import Foundation
import Testing
@testable import battlens

private let now = Date(timeIntervalSince1970: 1_800_000_000)

@Test func longSleepPutsBothEdgesFromTheClockDelta() throws {
    // Asleep for an hour; the boot-time timer fired as soon as it woke.
    let edges = try #require(SuspendClock.detectSuspend(
        previousSuspended: 120.5,
        currentSuspended: 3_720.5,
        now: now,
        lastKnownAwake: now.addingTimeInterval(-3_610)
    ))
    #expect(edges.wokeAt == now)
    #expect(edges.sleptAt == now.addingTimeInterval(-3_600))
}

@Test func shortSleepUsesTheSameFormula() throws {
    // Slept 8 s, woke, and the tick came 20 s later: both edges are 20 s late.
    let edges = try #require(SuspendClock.detectSuspend(
        previousSuspended: 0,
        currentSuspended: 8,
        now: now,
        lastKnownAwake: now.addingTimeInterval(-30)
    ))
    #expect(edges.wokeAt == now)
    #expect(edges.sleptAt == now.addingTimeInterval(-8))
}

@Test func noSleepReturnsNil() {
    #expect(SuspendClock.detectSuspend(
        previousSuspended: 42,
        currentSuspended: 42,
        now: now,
        lastKnownAwake: now.addingTimeInterval(-30)
    ) == nil)
}

@Test func subThresholdJitterIsIgnored() {
    #expect(SuspendClock.detectSuspend(
        previousSuspended: 42,
        currentSuspended: 42.999,
        now: now,
        lastKnownAwake: nil
    ) == nil)
    // A shrinking total (clock read skew) is not a suspend either.
    #expect(SuspendClock.detectSuspend(
        previousSuspended: 42,
        currentSuspended: 41.5,
        now: now,
        lastKnownAwake: nil
    ) == nil)
}

@Test func exactlyOneSecondCounts() throws {
    let edges = try #require(SuspendClock.detectSuspend(
        previousSuspended: 10,
        currentSuspended: 11,
        now: now,
        lastKnownAwake: nil
    ))
    #expect(edges.sleptAt == now.addingTimeInterval(-1))
}

@Test func sleptAtIsClampedToTheLastKnownAwakeMoment() throws {
    // The wall clock says only 60 s passed since the last check, but the
    // suspend clock grew by 600 s. Never start the sleep before that check.
    let lastCheck = now.addingTimeInterval(-60)
    let edges = try #require(SuspendClock.detectSuspend(
        previousSuspended: 0,
        currentSuspended: 600,
        now: now,
        lastKnownAwake: lastCheck
    ))
    #expect(edges.sleptAt == lastCheck)
    #expect(edges.wokeAt == now)
}

@Test func sleptAtNeverFollowsWokeAt() throws {
    // The wall clock stepped back, so the last check looks like it is in the future.
    let edges = try #require(SuspendClock.detectSuspend(
        previousSuspended: 0,
        currentSuspended: 90,
        now: now,
        lastKnownAwake: now.addingTimeInterval(45)
    ))
    #expect(edges.sleptAt == now)
    #expect(edges.wokeAt == now)
}

@Test func suspendAnnouncedByLogindIsNotReportedAgain() {
    var baseline = SuspendClock.Baseline(suspended: 5, now: now)
    // PrepareForSleep(true), then the boot-time tick fires on resume before
    // PrepareForSleep(false) arrives: the clock has grown but stays quiet.
    let duringSleep = baseline.check(suspended: 905, now: now.addingTimeInterval(930), sleepAnnounced: true)
    #expect(duringSleep == nil)
    // PrepareForSleep(false) moves the baseline past the suspend.
    baseline.reset(suspended: 905, now: now.addingTimeInterval(931))
    let nextTick = baseline.check(suspended: 905, now: now.addingTimeInterval(961), sleepAnnounced: false)
    #expect(nextTick == nil)
}

@Test func suspendLogindNeverAnnouncedTakesTheMissedPath() throws {
    var baseline = SuspendClock.Baseline(suspended: 5, now: now)
    let quietTick = baseline.check(suspended: 5, now: now.addingTimeInterval(30), sleepAnnounced: false)
    #expect(quietTick == nil)
    // rtcwake: 90 s suspended, no signal. The tick fires at resume.
    let wakeTick = baseline.check(suspended: 95, now: now.addingTimeInterval(150), sleepAnnounced: false)
    let edges = try #require(wakeTick)
    #expect(edges.sleptAt == now.addingTimeInterval(60))
    #expect(edges.wokeAt == now.addingTimeInterval(150))
    // Reported once only.
    let laterTick = baseline.check(suspended: 95, now: now.addingTimeInterval(180), sleepAnnounced: false)
    #expect(laterTick == nil)
}
