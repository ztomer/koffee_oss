import Foundation
import GRDB
import Combine

func sumCaffeine(_ doses: [DoseModel]) -> Double {
    doses.reduce(0) { $0 + $1.caffeineMg }
}
