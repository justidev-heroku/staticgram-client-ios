# Keep upstream MetricKit retention and lock checks. Never send a diagnostic automatically.
crash = "submodules/CrashReporting/Sources/CrashReportCollector.swift"
write(crash, read(crash) + "\n" + Path(PATCHES, "assets/XGDiagnostic.swift").read_text().replace("import Foundation\n",""))
replace(crash, "diagnosticJSON: diagnostic.jsonRepresentation()", "diagnosticJSON: xgDiagnostic(diagnostic.jsonRepresentation())")
review = "submodules/DebugSettingsUI/Sources/CrashReportsController.swift"
sub(review, r'            \.action\(ContextMenuActionItem\(text: "Send to Telegram Team".*?(?=            \.action\(ContextMenuActionItem\(text: "Share Log")', '')
replace(review, "private func view(_ report: CrashReport)", "func view(_ report: CrashReport)")
replace(review, "private func share(_ report: CrashReport)", "func share(_ report: CrashReport)")
write("submodules/DebugSettingsUI/Sources/XGCrashExport.swift", Path(PATCHES, "assets/XGCrashExport.swift").read_text())
replace(review, """    let json = directory.appendingPathComponent("crash.json")
    try report.diagnosticJSON.write(to: json)""", "    let files = try xgCrashExportFiles(report, in: directory)")
replace(review, "withFilesAtPaths: [json.path]", "withFilesAtPaths: files")
replace(review, "override: settings.showCrashReportAlerts, isInternalBuild: isInternalBuild", "override: settings.showCrashReportAlerts, isInternalBuild: true", count=2)
sub(review, r'        let controller = textAlertController\(sharedContext: context.sharedContext, title: "New Crash Log Available".*?\n        \]\)', '''        let ru = context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode.hasPrefix("ru")
        let controller = textAlertController(sharedContext: context.sharedContext, title: ru ? "Сбой XeroGram" : "XeroGram crash", text: ru ? "iOS сохранила отчёт о сбое. Он останется на устройстве, пока вы сами им не поделитесь." : "iOS saved a crash report. It stays on this device unless you share it.", actions: [
            TextAlertAction(type: .genericAction, title: ru ? "Позже" : "Later", action: {}),
            TextAlertAction(type: .defaultAction, title: ru ? "Посмотреть" : "View", action: { actions.view(pending[0]) }),
            TextAlertAction(type: .defaultAction, title: ru ? "Поделиться" : "Share", action: { actions.share(pending[0]) })
        ])''')
replace(review, "    let isInternalBuild = BuildConfig(baseAppBundleId: sharedContext.applicationBindings.appBundleId).isInternalBuild\n", "")
