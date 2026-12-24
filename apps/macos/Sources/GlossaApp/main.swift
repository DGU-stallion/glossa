import AppKit

#if DEBUG
if let flagIndex = CommandLine.arguments.firstIndex(of: "--export-screenshots"),
   CommandLine.arguments.count > flagIndex + 1 {
    let outputDir = CommandLine.arguments[flagIndex + 1]
    ScreenshotExporter.exportAll(to: outputDir)
    exit(0)
}
#endif

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
