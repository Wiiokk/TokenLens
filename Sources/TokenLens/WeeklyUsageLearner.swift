import Foundation

/// Online mixture of nonnegative predictors. Each learns units per observed percentage
/// point. No timer-driven spend or separate model file: replay the scoped ledger on open.
struct WeeklyUsageLearner {
    struct Work {
        let tokens, fresh, cached, output, requests: Double
        fileprivate var features: [Double] { [tokens, fresh, cached, output, requests] }
    }

    private struct Predictor {
        var units: Double
        var loss = 0.0
        var available = true

        mutating func observe(_ value: Double) {
            guard units > 0, value > 0 else {
                available = false
                return
            }
            // Discount old losses per completed step, not per poll. Limit the influence
            // of an atypical burst or usage originating on a different machine.
            loss = 0.8 * loss + min(1, abs(value / units - 1))
            units += 0.35 * (min(2 * units, max(0.5 * units, value)) - units)
        }
    }

    private var predictors = [Predictor]()
    private var referenceLoss = 0.0
    private var modelLoss = 0.0
    private(set) var checks = 0

    /// Evaluate both forecasts before updating any predictor with this step's label.
    mutating func observe(_ work: Work, baseline: Double?) {
        let features = work.features
        if predictors.isEmpty {
            predictors = features.map { Predictor(units: $0, available: $0 > 0) }
            return
        }
        if let baseline {
            referenceLoss = 0.8 * referenceLoss + min(1, abs(baseline - 1))
            modelLoss = 0.8 * modelLoss + min(1, abs(predict(work) - 1))
            checks += 1
        }
        for i in predictors.indices { predictors[i].observe(features[i]) }
    }

    var weight: Double {
        guard checks >= 2, referenceLoss > modelLoss else { return 0 }
        let mass = (1 - pow(0.8, Double(checks))) / 0.2
        let advantage = (referenceLoss - modelLoss) / max(0.1 * mass, referenceLoss)
        return min(0.8, Double(checks) / 5) * advantage
    }

    func predict(_ work: Work) -> Double {
        var sum = 0.0, mass = 0.0
        // Exponential weights favor consistently predictive signals. Shrink toward
        // total tokens while there is little evidence to distinguish components.
        for (i, pair) in zip(predictors, work.features).enumerated() where pair.0.available {
            let (predictor, value) = pair
            let share = (i == 0 ? 2.0 : 1.0) * exp(-2 * predictor.loss)
            sum += share * value / predictor.units
            mass += share
        }
        return mass > 0 ? sum / mass : 0
    }
}
