// Shared by the Runner app (starts and updates the activity) and the MeshSonarWidgets extension (draws it).
import ActivityKit
import Foundation

struct DriveActivityAttributes: ActivityAttributes {
  public struct ContentState: Codable, Hashable {
    /// Pings sent this drive.
    var pings: Int
    /// Pings that at least one repeater heard.
    var heard: Int
    /// Distinct repeaters heard this drive.
    var repeaters: Int
    /// Distance driven, already in the person's units ("12.4 mi").
    var distance: String
    /// One short line: "Pinging", "Next ping in 20 s", "Well covered here", "Radio reconnecting".
    var status: String
    /// The last ping was heard (green) or not (grey); nil before the first ping.
    var lastHeard: Bool?
  }

  /// When the drive started (the timer counts from it).
  var startedAt: Date
}
