import Foundation

public enum Configuration {
    public static let textLimit = ToolStandard.usualPage
    public static let searchLimit = 25
    public static let callTimeout = Duration.seconds(120)
    public static let eventTimeout = Duration.seconds(115)
    public static let settleLimit = Duration.seconds(3)
    public static let settlePoll = Duration.milliseconds(100)
    public static let titleWidth = 60
}
