import ChallengeLibrary
import SwiftUI

extension ChallengeStatus {
    var title: String {
        switch self {
        case .todo: "To Do"
        case .inProgress: "In progress"
        case .solved: "Solved"
        case .abandoned: "Abandoned"
        }
    }

    var symbolName: String {
        switch self {
        case .todo: "circle"
        case .inProgress: "circle.dashed"
        case .solved: "checkmark.circle"
        case .abandoned: "xmark.circle"
        }
    }

}
