import TTYTheme

/// A theme from stylesheet source, the way the app gets one.
func stylesheet(_ source: String) throws -> ResolvedTheme {
    ResolvedTheme(Cascade([try StyleSheetParser.parse(source, file: "test.css")]))
}
