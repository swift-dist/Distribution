import TestFlows

@main
enum DistributionTestsMain {
    static func main() async {
        await TestFlowCLI.run(DistributionFlowSuite.suite)
    }
}

enum DistributionFlowSuite {
    static let suite = TestSuite("distribution", title: "Distribution flow tests", tests: [
        invariantsFlow,
        indexFlow,
        latestFlow,
        machOFlow,
        artifactCheckFlow,
    ])
}
