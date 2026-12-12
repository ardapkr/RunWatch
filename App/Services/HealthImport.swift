import Foundation
import HealthKit
import RunCore

/// Reads heart rate that Huawei Health copied into Apple Health from the band's own workout.
/// Needs Huawei Health › Me › Settings › Data sharing › Health app, and a sync (open Huawei Health) after the run.
enum HealthImport {
    enum Failure: LocalizedError {
        case unavailable, noData
        var errorDescription: String? {
            switch self {
            case .unavailable:
                return "Apple Health isn't available to this install of RunWatch. Your free Apple ID may not allow it; the rest of the app works without it."
            case .noData:
                return "No heart rate in Apple Health for this run yet. Open Huawei Health so the band syncs, check Huawei Health › Me › Settings › Data sharing › Health app is on, then try again."
            }
        }
    }

    private static let store = HKHealthStore()

    static func heartRate(from start: Date, to end: Date) async throws -> [(t: Date, bpm: Int)] {
        guard HKHealthStore.isHealthDataAvailable() else { throw Failure.unavailable }
        let type = HKQuantityType(.heartRate)
        do {
            try await store.requestAuthorization(toShare: [], read: [type])
        } catch {
            // Most often: the install was signed without the HealthKit entitlement.
            throw Failure.unavailable
        }
        let query = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: type, predicate: HKQuery.predicateForSamples(withStart: start, end: end))],
            sortDescriptors: [SortDescriptor(\.startDate)])
        let unit = HKUnit.count().unitDivided(by: .minute())
        let samples = try await query.result(for: store)
            .map { (t: $0.startDate, bpm: Int($0.quantity.doubleValue(for: unit).rounded())) }
        // iOS hides whether read access was granted: a denial looks like an empty result.
        guard !samples.isEmpty else { throw Failure.noData }
        return samples
    }
}
