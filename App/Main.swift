import SwiftUI
import Tools

/// Coding agents start this same program as their helper. It then only hands the question over and ends, and no app opens.
@main
enum Main {
    static func main() {
        if let agent = AgentHelper.agent(in: CommandLine.arguments) { AgentHelper.run(agent) }
        NotchStageApp.main()
    }
}
