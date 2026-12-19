import TestFlows

@main
enum DistributionTestsMain {
    static func main() async {
        await TestFlowCLI.run(
            suite: DistributionFlowSuite.self
        )
    }
}

enum DistributionFlowSuite: TestFlowRegistry {
    static let title = "Distribution flow tests"

    static let flows: [TestFlow] = [
        invariantsFlow,
        indexFlow,
        latestFlow,
        machOFlow,
        artifactCheckFlow,
    ]
}
