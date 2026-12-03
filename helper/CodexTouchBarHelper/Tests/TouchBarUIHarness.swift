import AppKit
import CodexTouchBarCore

@main
struct TouchBarUIHarness {
    @MainActor static func main() throws {
        _ = NSApplication.shared

        // 1. Legacy ForegroundTarget & rapid TouchBarController cycle invariants
        let tokens: Set<String> = ["Codex", "ChatGPT", "com.openai.codex"]
        precondition(ForegroundTarget.resolve(bundleIdentifier: "dev.zcode.app", candidates: ["ChatGPT"], codexTokens: tokens) == .zcode)
        precondition(ForegroundTarget.resolve(bundleIdentifier: "com.openai.codex", candidates: ["ZCode"], codexTokens: tokens) == .codex)
        precondition(ForegroundTarget.resolve(bundleIdentifier: "com.google.antigravity", candidates: ["Antigravity"], codexTokens: tokens) == .antigravity)
        precondition(ForegroundTarget.resolve(bundleIdentifier: nil, candidates: ["Antigravity"], codexTokens: tokens) == .antigravity)
        precondition(ForegroundTarget.resolve(bundleIdentifier: "com.apple.Terminal", candidates: ["Terminal"], codexTokens: tokens) == .none)
        precondition(ForegroundTarget.resolve(bundleIdentifier: nil, candidates: ["ChatGPT"], codexTokens: tokens) == .codex)
        precondition(ForegroundTarget.quotaTarget(frontmost: .zcode, selection: .codex) == .codex)
        precondition(ForegroundTarget.quotaTarget(frontmost: .zcode, selection: .zcode(.go)) == .zcode)
        precondition(ForegroundTarget.quotaTarget(frontmost: .zcode, selection: nil) == .zcode)
        precondition(ForegroundTarget.quotaTarget(frontmost: .none, selection: .codex) == .none)
        precondition(ForegroundTarget.quotaTarget(frontmost: .codex, selection: .zcode(.go)) == .codex)

        let controller = TouchBarController(usesSystemTouchBar: false)
        var timings: [Double] = []
        for _ in 0..<100 {
            let start = CFAbsoluteTimeGetCurrent()
            controller.show(for: .codex)
            controller.show(for: .zcode)
            controller.hideAnimated()
            controller.show(for: .codex)
            timings.append((CFAbsoluteTimeGetCurrent() - start) * 1000)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))
        precondition(controller.isPresented && controller.target == .codex, "late hide must not dismiss current panel")
        controller.hideAnimated()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        precondition(!controller.isPresented)
        timings.sort()
        print("100 rapid synthetic target cycles: PASS; p95 dispatch ms=\(timings[94]) (system presentation disabled)")

        // 2. Output preview directory
        let directory = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "/tmp/codex-touchbar-preview")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        // 3. Build representative models for all 6 harnesses + stale/detail states
        let now = Int(Date().timeIntervalSince1970)
        let baseFrame = NSRect(x: 0, y: 0, width: 720, height: 30)

        var codexSnap = UsageSnapshot.placeholder
        codexSnap.primary = LimitWindow(name: "codex", usedPercent: 39, windowMinutes: 10_080, resetsAt: now + 5 * 86_400 + 3_600)
        codexSnap.secondary = LimitWindow(name: "codex-5h", usedPercent: 18, windowMinutes: 300, resetsAt: now + 3 * 3_600)
        codexSnap.resetCreditsAvailable = 3
        codexSnap.resetCreditsExpiresAt = now + 14 * 86_400
        codexSnap.yesterdayTokens = 791_733_914
        codexSnap.cumulativeTokens = 15_439_107_907
        codexSnap.contextWindow = 258_000
        codexSnap.planType = "Pro"
        codexSnap.source = "app-server"
        codexSnap.fetchedAt = now

        var codexStaleSnap = codexSnap
        codexStaleSnap.primary = LimitWindow(name: "codex", usedPercent: 78, windowMinutes: 10_080, resetsAt: now + 5 * 86_400 + 3_600)
        codexStaleSnap.resetCreditsAvailable = 1
        codexStaleSnap.resetCreditsExpiresAt = now + 6 * 3_600
        codexStaleSnap.error = "Remote quota refresh timed out (showing cached)"

        var zcodeSnap = ZCodeUsageSnapshot.placeholder
        zcodeSnap.provider = .go
        zcodeSnap.goRolling = ZCodeQuota(usedPercent: 23, resetsAt: 1_788_939_447)
        zcodeSnap.goWeekly = ZCodeQuota(usedPercent: 81, resetsAt: 1_789_344_000)
        zcodeSnap.goMonthly = ZCodeQuota(usedPercent: 94, resetsAt: 1_789_004_067)
        zcodeSnap.glmPrimary = ZCodeQuota(usedPercent: 27, resetsAt: 1_788_929_097)
        zcodeSnap.glmWeekly = ZCodeQuota(usedPercent: 72, resetsAt: 1_789_106_366)
        zcodeSnap.commandCodeRolling = ZCodeQuota(usedPercent: 27, resetsAt: 1_790_000_000)
        zcodeSnap.commandCodeWeekly = ZCodeQuota(usedPercent: 45, resetsAt: 1_790_200_000)
        zcodeSnap.commandCodeMonthly = ZCodeQuota(usedPercent: 60, resetsAt: 1_791_000_000)
        zcodeSnap.todayTokens = 12_345_678
        zcodeSnap.cumulativeTokens = 1_234_567_890
        zcodeSnap.statsReady = true
        zcodeSnap.fetchedAt = now

        var zcodeGoatSnap = zcodeSnap
        zcodeGoatSnap.provider = .commandCode

        var dshSnap = try JSONDecoder().decode(
            DSHUsageSnapshot.self,
            from: Data(#"{"currency":"USD","currencySymbol":"$"}"#.utf8)
        )
        dshSnap.plan = "go"
        dshSnap.rolling = ZCodeQuota(usedPercent: 32, resetsAt: 1_788_939_447)
        dshSnap.weekly = ZCodeQuota(usedPercent: 58, resetsAt: 1_789_344_000)
        dshSnap.monthly = ZCodeQuota(usedPercent: 74, resetsAt: 1_789_004_067)
        dshSnap.todayTokens = 4_820_000
        dshSnap.cumulativeTokens = 186_400_000
        dshSnap.todayCalls = 142
        dshSnap.todayCost = 1.86
        dshSnap.totalCost = 42.50
        dshSnap.currency = "USD"
        dshSnap.currencySymbol = "$"
        dshSnap.balance = 48.20
        dshSnap.balanceCurrency = "USD"
        dshSnap.mostActiveModel = "deepseek/deepseek-reasoner"
        dshSnap.fetchedAt = now

        var openCodeSnap = try JSONDecoder().decode(OpenCodeUsageSnapshot.self, from: Data("{}".utf8))
        openCodeSnap.goRolling = ZCodeQuota(usedPercent: 16, resetsAt: 1_788_939_447)
        openCodeSnap.goWeekly = ZCodeQuota(usedPercent: 41, resetsAt: 1_789_344_000)
        openCodeSnap.goMonthly = ZCodeQuota(usedPercent: 64, resetsAt: 1_789_004_067)
        openCodeSnap.todayTokens = 8_910_000
        openCodeSnap.cumulativeTokens = 642_000_000
        openCodeSnap.sessionCount = 7
        openCodeSnap.latestModel = "anthropic/claude-opus-4-5-20260115"
        openCodeSnap.fetchedAt = now

        var claudeSnap = try JSONDecoder().decode(ClaudeUsageSnapshot.self, from: Data("{}".utf8))
        claudeSnap.todayTokens = 18_400_000
        claudeSnap.yesterdayTokens = 24_200_000
        claudeSnap.cumulativeTokens = 928_500_000
        claudeSnap.todayMessages = 64
        claudeSnap.cacheHitRatio = 0.84
        claudeSnap.latestModel = "claude-opus-4-5-20260115"
        claudeSnap.fetchedAt = now

        var antigravitySnap = AntigravityUsageSnapshot()
        antigravitySnap.gemini5h = ZCodeQuota(usedPercent: 24, resetsAt: 1_788_939_447)
        antigravitySnap.geminiWeekly = ZCodeQuota(usedPercent: 52, resetsAt: 1_789_344_000)
        antigravitySnap.thirdParty5h = ZCodeQuota(usedPercent: 35, resetsAt: 1_788_943_047)
        antigravitySnap.thirdPartyWeekly = ZCodeQuota(usedPercent: 78, resetsAt: 1_789_344_000)
        antigravitySnap.quotaUpdatedAt = now - 30
        antigravitySnap.quotaSource = "cockpit-cache"
        antigravitySnap.todayTokens = 14_620_000
        antigravitySnap.yesterdayTokens = 31_400_000
        antigravitySnap.cumulativeTokens = 482_300_000
        antigravitySnap.latestModel = "gemini-3-pro"
        antigravitySnap.statsReady = true
        antigravitySnap.fetchedAt = now

        // 4. Legacy UsageTouchBarView & ZCodeTouchBarView compatibility checks
        let codexView = UsageTouchBarView(frame: baseFrame)
        precondition(codexView.intrinsicContentSize == NSSize(width: 720, height: 30))
        codexView.alphaValue = 1
        codexView.snapshot = codexSnap
        codexView.displayTitle = "GPT"
        precondition(codexView.panelModel.accent == .gptEmerald)
        codexView.displayTitle = "Codex"
        precondition(codexView.panelModel.accent == .codexLime)

        var maxCodex = codexSnap
        maxCodex.yesterdayTokens = Int.max
        maxCodex.cumulativeTokens = Int.max
        let codexRows = UsageFormatting.tokenRows(maxCodex)
        assertSummaryFits(codexRows.0)
        assertSummaryFits(codexRows.1)

        let zcodeView = ZCodeTouchBarView(frame: baseFrame)
        precondition(zcodeView.intrinsicContentSize == NSSize(width: 720, height: 30))
        zcodeView.snapshot = zcodeSnap
        precondition(zcodeView.summaryRows.second == "周余 19%")
        var goWithoutWeekly = zcodeSnap
        goWithoutWeekly.goWeekly = nil
        zcodeView.snapshot = goWithoutWeekly
        precondition(zcodeView.summaryRows.second == "周余 --%")
        zcodeView.snapshot = zcodeSnap
        (zcodeView.subviews.first as? NSButton)?.performClick(nil)
        precondition(zcodeView.showsDetails)
        (zcodeView.subviews.first as? NSButton)?.performClick(nil)
        precondition(!zcodeView.showsDetails)

        var glmSnap = zcodeSnap
        glmSnap.provider = .glm
        zcodeView.snapshot = glmSnap
        precondition(zcodeView.summaryRows.second == "累计 \(UsageFormatting.tokenCount(glmSnap.cumulativeTokens))")

        var unknownSnap = ZCodeUsageSnapshot.placeholder
        unknownSnap.todayTokens = 1_000_000
        unknownSnap.cumulativeTokens = Int.max
        unknownSnap.statsReady = true
        zcodeView.snapshot = unknownSnap
        precondition(zcodeView.summaryRows.second == "累计 \(UsageFormatting.tokenCount(Int.max))")

        zcodeView.snapshot = zcodeGoatSnap
        precondition(zcodeView.summaryRows.second == "周余 55%")
        var goatWithoutWeekly = zcodeGoatSnap
        goatWithoutWeekly.commandCodeWeekly = nil
        zcodeView.snapshot = goatWithoutWeekly
        precondition(zcodeView.summaryRows.second == "周余 --%")

        var maxGo = zcodeSnap
        maxGo.provider = .go
        maxGo.todayTokens = Int.max
        maxGo.goWeekly = ZCodeQuota(usedPercent: 0)
        zcodeView.snapshot = maxGo
        assertSummaryFits(zcodeView.summaryRows.today)
        assertSummaryFits(zcodeView.summaryRows.second)

        maxGo.provider = .glm
        maxGo.cumulativeTokens = Int.max
        zcodeView.snapshot = maxGo
        assertSummaryFits(zcodeView.summaryRows.second)

        // 5. UnifiedTouchBarView layout fit, tap-to-expand, and @2x preview rendering
        let codexModel = codexSnap.toPanelModel(displayTitle: "Codex")
        let codexStaleModel = codexStaleSnap.toPanelModel(displayTitle: "Codex")
        let zcodeGoModel = zcodeSnap.toPanelModel(lastKnownProvider: .go)
        let zcodeGoatModel = zcodeGoatSnap.toPanelModel(lastKnownProvider: .commandCode)
        let dshModel = dshSnap.toPanelModel()
        let openCodeModel = openCodeSnap.toPanelModel()
        let claudeModel = claudeSnap.toPanelModel()
        let antigravityModel = antigravitySnap.toPanelModel(now: now)

        precondition(antigravityModel.harness == .antigravity)
        precondition(antigravityModel.title == "AGY")
        precondition(antigravityModel.accent == .antigravityIndigo)
        precondition(antigravityModel.health == .live)
        precondition(antigravityModel.details.map(\.title) == ["Gem 5h", "Gem 周", "3P 5h", "3P 周", "最近模型"])

        var maxAntigravity = antigravitySnap
        maxAntigravity.todayTokens = Int.max
        maxAntigravity.cumulativeTokens = Int.max
        let maxAntigravityModel = maxAntigravity.toPanelModel(now: now)

        // 5.5 v0.5.0 Universal Harness × Subscription Routing models & stacked badge checks
        var freshZcodeSnap = zcodeSnap
        freshZcodeSnap.goRolling = ZCodeQuota(usedPercent: 23, resetsAt: now + 3 * 3_600)
        freshZcodeSnap.goWeekly = ZCodeQuota(usedPercent: 81, resetsAt: now + 4 * 86_400)
        freshZcodeSnap.goMonthly = ZCodeQuota(usedPercent: 94, resetsAt: now + 18 * 86_400)
        freshZcodeSnap.glmPrimary = ZCodeQuota(usedPercent: 27, resetsAt: now + 4 * 3_600)
        freshZcodeSnap.glmWeekly = ZCodeQuota(usedPercent: 72, resetsAt: now + 5 * 86_400)
        freshZcodeSnap.commandCodeRolling = ZCodeQuota(usedPercent: 27, resetsAt: now + 3 * 3_600)
        freshZcodeSnap.commandCodeWeekly = ZCodeQuota(usedPercent: 45, resetsAt: now + 4 * 86_400)
        freshZcodeSnap.commandCodeMonthly = ZCodeQuota(usedPercent: 60, resetsAt: now + 20 * 86_400)

        var freshAntigravitySnap = antigravitySnap
        freshAntigravitySnap.gemini5h = ZCodeQuota(usedPercent: 24, resetsAt: now + 3 * 3_600)
        freshAntigravitySnap.geminiWeekly = ZCodeQuota(usedPercent: 52, resetsAt: now + 4 * 86_400)
        freshAntigravitySnap.thirdParty5h = ZCodeQuota(usedPercent: 35, resetsAt: now + 4 * 3_600)
        freshAntigravitySnap.thirdPartyWeekly = ZCodeQuota(usedPercent: 78, resetsAt: now + 5 * 86_400)
        freshAntigravitySnap.latestModel = "claude-opus-4-6-thinking"

        let routingPools = SubscriptionPoolSnapshots(
            codex: codexSnap,
            zcode: freshZcodeSnap,
            dsh: dshSnap,
            opencode: openCodeSnap,
            claude: claudeSnap,
            antigravity: freshAntigravitySnap
        )

        let (dshGptModel, dshGptRoute) = SubscriptionPanelComposer.compose(
            harness: .dsh,
            signal: ActiveModelSignal(
                harness: .dsh,
                providerID: "dsh-codex-subscription",
                modelID: "gpt-5.4",
                source: "dsh-sqlite",
                observedAt: now
            ),
            pools: routingPools,
            now: now
        )
        precondition(dshGptRoute.pool == .codexOfficial)
        precondition(dshGptModel.title == "DSH" && dshGptModel.subtitleTag == "GPT" && dshGptModel.accent == .gptEmerald)

        let (dshApiModel, dshApiRoute) = SubscriptionPanelComposer.compose(
            harness: .dsh,
            signal: ActiveModelSignal(
                harness: .dsh,
                providerID: "deepseek",
                modelID: "deepseek-r1",
                baseURLHost: "api.deepseek.com",
                source: "dsh-sqlite",
                observedAt: now
            ),
            pools: routingPools,
            now: now
        )
        precondition(dshApiRoute.pool == .payAsYouGo)
        precondition(dshApiModel.title == "DSH" && dshApiModel.subtitleTag == "API" && dshApiModel.accent == .dshCobalt)

        let (agy3pModel, agy3pRoute) = SubscriptionPanelComposer.compose(
            harness: .antigravity,
            signal: ActiveModelSignal(
                harness: .antigravity,
                modelID: "claude-opus-4-6-thinking",
                source: "agy-transcript",
                observedAt: now
            ),
            pools: routingPools,
            now: now
        )
        precondition(agy3pRoute.pool == .antigravityThirdParty)
        precondition(agy3pModel.title == "AGY" && agy3pModel.subtitleTag == "3P" && agy3pModel.accent == .goatViolet)

        let (claudeGlmModel, claudeGlmRoute) = SubscriptionPanelComposer.compose(
            harness: .claude,
            signal: ActiveModelSignal(
                harness: .claude,
                providerID: "glm",
                modelID: "glm-4.7",
                baseURLHost: "open.bigmodel.cn",
                source: "claude-settings",
                observedAt: now
            ),
            pools: routingPools,
            now: now
        )
        precondition(claudeGlmRoute.pool == .glmCodingPlan)
        precondition(claudeGlmModel.title == "Claude" && claudeGlmModel.subtitleTag == "GLM" && claudeGlmModel.accent == .zcodeCyan)

        let (claudeGoatModel, _) = SubscriptionPanelComposer.compose(
            harness: .claude,
            signal: ActiveModelSignal(
                harness: .claude,
                providerID: "commandcode",
                modelID: "claude-opus-4-6",
                baseURLHost: "api.commandcode.ai",
                source: "claude-settings",
                observedAt: now
            ),
            pools: routingPools,
            now: now
        )
        precondition(claudeGoatModel.title == "Claude" && claudeGoatModel.subtitleTag == "GOAT")

        let (openCodeGptModel, _) = SubscriptionPanelComposer.compose(
            harness: .opencode,
            signal: ActiveModelSignal(
                harness: .opencode,
                providerID: "openai",
                modelID: "gpt-5.4",
                source: "opencode-session",
                observedAt: now
            ),
            pools: routingPools,
            now: now
        )
        precondition(openCodeGptModel.title == "OpenC" && openCodeGptModel.subtitleTag == "GPT")

        // 5.6 v0.6.0 Claude Official 5h/7d & Static Effort Micro-Badge models
        var claudeOfficialSnap = claudeSnap
        claudeOfficialSnap.fiveHour = ZCodeQuota(usedPercent: 28, resetsAt: now + 3 * 3_600 + 1_200)
        claudeOfficialSnap.sevenDay = ZCodeQuota(usedPercent: 61, resetsAt: now + 4 * 86_400 + 7_200)
        claudeOfficialSnap.sevenDayOpus = ZCodeQuota(usedPercent: 45, resetsAt: now + 4 * 86_400)
        claudeOfficialSnap.sevenDaySonnet = ZCodeQuota(usedPercent: 22, resetsAt: now + 4 * 86_400)
        claudeOfficialSnap.quotaUpdatedAt = now - 45
        claudeOfficialSnap.quotaSource = "claude-desktop-cache"
        var officialPools = routingPools
        officialPools.claude = claudeOfficialSnap
        let (claudeOfficialModel, claudeOfficialRoute) = SubscriptionPanelComposer.compose(
            harness: .claude,
            signal: ActiveModelSignal(
                harness: .claude,
                providerID: "anthropic",
                modelID: "claude-opus-4-6",
                baseURLHost: "api.anthropic.com",
                source: "claude-jsonl",
                observedAt: now,
                evidence: .recentRequest,
                effort: "high"
            ),
            pools: officialPools,
            now: now
        )
        precondition(claudeOfficialRoute.pool == .claudeOfficial)
        precondition(claudeOfficialModel.harness == .claude && claudeOfficialModel.title == "Claude")
        precondition(claudeOfficialModel.subtitleTag == nil && claudeOfficialModel.accent == .claudeTerracotta)
        precondition(claudeOfficialModel.effortBadge == "high")
        if case .quotaBar("5小时", let fiveH?, _, _) = claudeOfficialModel.row1,
           case .quotaBar("1周", let sevenD?, _, _) = claudeOfficialModel.row2 {
            precondition(fiveH == 28 && sevenD == 61)
        } else {
            preconditionFailure("expected official Claude 5小时/1周 quota bars")
        }

        var effortAgySnap = freshAntigravitySnap
        effortAgySnap.latestModel = "gemini-3-pro"
        var effortPools = routingPools
        effortPools.antigravity = effortAgySnap
        let (effortDetailModel, _) = SubscriptionPanelComposer.compose(
            harness: .antigravity,
            signal: ActiveModelSignal(
                harness: .antigravity,
                modelID: "gemini-3-pro",
                source: "agy-transcript",
                observedAt: now,
                evidence: .recentRequest,
                effort: "ultra"
            ),
            pools: effortPools,
            now: now
        )
        precondition(effortDetailModel.effortBadge == "ultra" && effortDetailModel.details.count == 5)

        let allModels = [
            codexModel, codexStaleModel, zcodeGoModel, zcodeGoatModel,
            dshModel, openCodeModel, claudeModel, antigravityModel, maxAntigravityModel,
            dshGptModel, dshApiModel, agy3pModel, claudeGlmModel, claudeGoatModel, openCodeGptModel,
            claudeOfficialModel, effortDetailModel
        ]
        for model in allModels {
            assertPanelFits(model)
        }
        assertDetailColumnsFit(antigravityModel)
        assertDetailColumnsFit(claudeOfficialModel)
        assertDetailColumnsFit(effortDetailModel)
        for badge in ["low", "medium", "high", "xhigh", "max", "ultra", "fast"] {
            assertEffortBadgeFits(badge: badge, summary1: effortDetailModel.detailSummary1, summary2: effortDetailModel.detailSummary2)
        }
        for (title, tag) in [
            ("DSH", "Go"), ("DSH", "GPT"), ("DSH", "API"),
            ("AGY", "Gem"), ("AGY", "3P"),
            ("Claude", "GLM"), ("Claude", "GOAT"), ("Claude", "Go"), ("Claude", "API"),
            ("OpenC", "GPT"), ("OpenC", "Go"), ("OpenC", "GOAT")
        ] {
            assertStackedIdentityFits(title: title, subtitleTag: tag)
        }

        let unified = UnifiedTouchBarView(frame: baseFrame, model: codexModel)
        precondition(unified.intrinsicContentSize == TouchBarMetrics.canvasSize)

        var toggleEvents: [Bool] = []
        unified.onToggleDetails = { expanded in toggleEvents.append(expanded) }

        // Render all 10 required @2x preview strips
        unified.model = codexModel
        let codexRep = try renderRetina(unified, to: directory.appendingPathComponent("01-codex.png"))
        precondition(codexRep.pixelsWide == 1440 && codexRep.pixelsHigh == 60)

        unified.model = codexStaleModel
        precondition(codexStaleModel.health == .stale)
        let staleRep = try renderRetina(unified, to: directory.appendingPathComponent("02-codex-stale.png"))
        // Verify top-right stale indicator dot is painted at top-right (not flipped upside-down)
        let dotColor = staleRep.colorAt(x: 1423, y: 14) // (711.5 * 2, 7 * 2) inside stale dot (x:709..714, y:4.5..9.5)
        precondition((dotColor?.redComponent ?? 0) > 0.7 && (dotColor?.greenComponent ?? 0) > 0.4,
                     "stale indicator dot must render at top-right in correct orientation, got \(String(describing: dotColor))")

        unified.model = zcodeGoModel
        _ = try renderRetina(unified, to: directory.appendingPathComponent("03-zcode-go.png"))

        unified.model = zcodeGoatModel
        _ = try renderRetina(unified, to: directory.appendingPathComponent("04-zcode-goat.png"))

        unified.model = dshModel
        _ = try renderRetina(unified, to: directory.appendingPathComponent("05-dsh.png"))

        unified.model = openCodeModel
        _ = try renderRetina(unified, to: directory.appendingPathComponent("06-opencode.png"))

        unified.model = claudeModel
        _ = try renderRetina(unified, to: directory.appendingPathComponent("07-claude.png"))

        // Tap-to-expand detail mode test + 08-detail-expanded.png
        unified.model = zcodeGoModel
        precondition(!unified.showsDetails)
        (unified.subviews.first as? NSButton)?.performClick(nil)
        precondition(unified.showsDetails && toggleEvents == [true])
        _ = try renderRetina(unified, to: directory.appendingPathComponent("08-detail-expanded.png"))
        (unified.subviews.first as? NSButton)?.performClick(nil)
        precondition(!unified.showsDetails && toggleEvents == [true, false])

        // Antigravity compact + 5-column detail mode previews (09 & 10)
        unified.model = antigravityModel
        precondition(!unified.showsDetails)
        let agyRep = try renderRetina(unified, to: directory.appendingPathComponent("09-antigravity.png"))
        precondition(agyRep.pixelsWide == 1440 && agyRep.pixelsHigh == 60)
        (unified.subviews.first as? NSButton)?.performClick(nil)
        precondition(unified.showsDetails && toggleEvents == [true, false, true])
        let agyDetailRep = try renderRetina(unified, to: directory.appendingPathComponent("10-antigravity-detail.png"))
        precondition(agyDetailRep.pixelsWide == 1440 && agyDetailRep.pixelsHigh == 60)
        (unified.subviews.first as? NSButton)?.performClick(nil)
        precondition(!unified.showsDetails && toggleEvents == [true, false, true, false])

        // v0.5.0 routed stacked-badge previews (11 - 14)
        unified.model = dshGptModel
        let dshGptRep = try renderRetina(unified, to: directory.appendingPathComponent("11-dsh-gpt.png"))
        precondition(dshGptRep.pixelsWide == 1440 && dshGptRep.pixelsHigh == 60)

        unified.model = dshApiModel
        let dshApiRep = try renderRetina(unified, to: directory.appendingPathComponent("12-dsh-api.png"))
        precondition(dshApiRep.pixelsWide == 1440 && dshApiRep.pixelsHigh == 60)

        unified.model = agy3pModel
        let agy3pRep = try renderRetina(unified, to: directory.appendingPathComponent("13-agy-3p.png"))
        precondition(agy3pRep.pixelsWide == 1440 && agy3pRep.pixelsHigh == 60)

        unified.model = claudeGlmModel
        let claudeGlmRep = try renderRetina(unified, to: directory.appendingPathComponent("14-claude-glm.png"))
        precondition(claudeGlmRep.pixelsWide == 1440 && claudeGlmRep.pixelsHigh == 60)

        // v0.6.0 previews (15: Claude official 5h/7d, 16: Expanded 5-column detail with static Effort micro-badge)
        unified.model = claudeOfficialModel
        precondition(!unified.showsDetails)
        let claudeOfficialRep = try renderRetina(unified, to: directory.appendingPathComponent("15-claude-official.png"))
        precondition(claudeOfficialRep.pixelsWide == 1440 && claudeOfficialRep.pixelsHigh == 60)

        unified.model = effortDetailModel
        unified.setDetailsExpanded(true)
        precondition(unified.showsDetails)
        let effortDetailRep = try renderRetina(unified, to: directory.appendingPathComponent("16-effort-detail.png"))
        precondition(effortDetailRep.pixelsWide == 1440 && effortDetailRep.pixelsHigh == 60)
        unified.setDetailsExpanded(false)
        precondition(!unified.showsDetails)

        // 6. TouchBarController unified v0.4.0 API cycle check across all 6 harnesses
        var controllerToggles: [Bool] = []
        controller.onToggleDetails = { controllerToggles.append($0) }
        for model in [codexModel, zcodeGoModel, dshModel, openCodeModel, claudeModel, antigravityModel] {
            controller.show(model: model)
            precondition(
                controller.isPresented
                    && controller.activeHarness == model.harness
                    && controller.target == ForegroundTarget(harness: model.harness)
            )
            controller.update(model: model)
        }
        controller.setDetailsExpanded(true)
        controller.setDetailsExpanded(false)
        controller.hideImmediately()
        precondition(!controller.isPresented)

        // 7. MenuBarController smoke & v0.6.0 live quota / effort / evidence / accessibility tests
        var selectedLocks: [HarnessID?] = []
        var toggledQuotaEvents: [Bool] = []
        var selectedQuotaModes: [MenuBarQuotaMode] = []
        let menuBar = MenuBarController(
            onSelectLock: { selectedLocks.append($0) },
            onRefreshNow: {},
            onOpenAccessibilitySettings: {},
            onOpenLogsFolder: {},
            onQuit: {},
            onToggleMenuBarQuota: { toggledQuotaEvents.append($0) },
            onSelectMenuBarQuotaMode: { selectedQuotaModes.append($0) }
        )
        menuBar.update(status: MenuBarStatus(
            activeFrontmost: .antigravity,
            lockedHarness: nil,
            displayedModel: antigravityModel,
            accessibilityTrusted: false,
            harnessHealth: [
                .codex: MenuBarHarnessEntry(health: .stale, detail: "Timeout", updatedAt: now - 120),
                .zcode: MenuBarHarnessEntry(health: .live, detail: nil, updatedAt: now - 5),
                .dsh: MenuBarHarnessEntry(health: .live, detail: nil, updatedAt: now - 30),
                .opencode: MenuBarHarnessEntry(health: .error, detail: "Missing API key", updatedAt: nil),
                .claude: MenuBarHarnessEntry(health: .live, detail: nil, updatedAt: now - 2),
                .antigravity: MenuBarHarnessEntry(health: .live, detail: nil, updatedAt: now - 10)
            ]
        ))
        // Clarified Accessibility copy when untrusted
        precondition(
            menuBar.menuItems.contains(where: { $0.title == "ZCode 选型秒切（辅助功能）：未授权（仅免发消息需要）" }),
            "expected clarified untrusted accessibility item"
        )
        // Live Menu Bar quota formatting: .remaining mode (24% used -> 76%, 52% used -> 48%)
        let remainingAttr = menuBar.statusBarAttributedTitle
        precondition(remainingAttr?.string == "AGY 76%·48%", "expected AGY 76%·48%, got \(String(describing: remainingAttr?.string))")
        precondition((remainingAttr?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor) == .labelColor)

        // Live Menu Bar quota formatting: .used mode
        menuBar.update(status: MenuBarStatus(
            activeFrontmost: .antigravity,
            lockedHarness: nil,
            displayedModel: antigravityModel,
            accessibilityTrusted: true,
            harnessHealth: [.antigravity: MenuBarHarnessEntry(health: .live, detail: nil, updatedAt: now)],
            showMenuBarQuota: true,
            menuBarQuotaMode: .used
        ))
        precondition(
            menuBar.menuItems.contains(where: { $0.title == "ZCode 选型秒切（辅助功能）：已授权" }),
            "expected clarified trusted accessibility item"
        )
        let usedAttr = menuBar.statusBarAttributedTitle
        precondition(usedAttr?.string == "AGY 24%·52%", "expected AGY 24%·52%, got \(String(describing: usedAttr?.string))")
        precondition((usedAttr?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor) == .labelColor)

        // Critical red state (>= 95% used / <= 5% remaining)
        var criticalAgySnap = antigravitySnap
        criticalAgySnap.gemini5h = ZCodeQuota(usedPercent: 97, resetsAt: now + 3_600)
        let criticalAgyModel = criticalAgySnap.toPanelModel(now: now)
        menuBar.update(status: MenuBarStatus(
            activeFrontmost: .antigravity,
            lockedHarness: nil,
            displayedModel: criticalAgyModel,
            accessibilityTrusted: true,
            harnessHealth: [.antigravity: MenuBarHarnessEntry(health: .live, detail: nil, updatedAt: now)],
            showMenuBarQuota: true,
            menuBarQuotaMode: .remaining
        ))
        let criticalAttr = menuBar.statusBarAttributedTitle
        precondition(criticalAttr?.string == "AGY 3%·48%", "expected AGY 3%·48%, got \(String(describing: criticalAttr?.string))")
        precondition((criticalAttr?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor) == .systemRed)

        // Stale dimmed state
        menuBar.update(status: MenuBarStatus(
            activeFrontmost: .codex,
            lockedHarness: nil,
            displayedModel: codexStaleModel,
            accessibilityTrusted: true,
            harnessHealth: [.codex: MenuBarHarnessEntry(health: .stale, detail: "Timeout", updatedAt: now - 120)],
            showMenuBarQuota: true,
            menuBarQuotaMode: .remaining
        ))
        let staleAttr = menuBar.statusBarAttributedTitle
        precondition(staleAttr?.string == "Codex 22%", "expected Codex 22%, got \(String(describing: staleAttr?.string))")
        precondition((staleAttr?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor) == .secondaryLabelColor)

        // Toggle off -> nil / icon-only
        menuBar.update(status: MenuBarStatus(
            activeFrontmost: .antigravity,
            lockedHarness: nil,
            displayedModel: antigravityModel,
            accessibilityTrusted: true,
            harnessHealth: [.antigravity: MenuBarHarnessEntry(health: .live, detail: nil, updatedAt: now)],
            showMenuBarQuota: false,
            menuBarQuotaMode: .remaining
        ))
        precondition(menuBar.statusBarAttributedTitle == nil, "toggle off must clear live quota title")

        // Verify dropdown toggle & mode menu items + checkmarks + callbacks
        let toggleItem = menuBar.menuItems.first(where: { $0.title == "菜单栏显示额度" })
        let remainingModeItem = menuBar.menuItems.first(where: { $0.title == "额度口径：显示剩余 %" })
        let usedModeItem = menuBar.menuItems.first(where: { $0.title == "额度口径：显示已用 %" })
        precondition(toggleItem?.state == .off && remainingModeItem?.state == .on && usedModeItem?.state == .off)
        if let action = toggleItem?.action, let target = toggleItem?.target as? NSObject {
            target.perform(action, with: toggleItem)
        }
        if let action = usedModeItem?.action, let target = usedModeItem?.target as? NSObject {
            target.perform(action, with: usedModeItem)
        }
        precondition(toggledQuotaEvents == [true] && selectedQuotaModes == [.used])

        menuBar.update(status: MenuBarStatus(
            activeFrontmost: .claude,
            lockedHarness: .antigravity,
            displayedModel: antigravityModel,
            accessibilityTrusted: true,
            harnessHealth: [.antigravity: MenuBarHarnessEntry(health: .live, detail: nil, updatedAt: now)]
        ))
        precondition(menuBar.statusHeaderTitle == "当前锁定: Antigravity（前台: Claude）")

        menuBar.update(status: MenuBarStatus(
            activeFrontmost: .dsh,
            lockedHarness: nil,
            displayedModel: dshGptModel,
            accessibilityTrusted: true,
            harnessHealth: [.dsh: MenuBarHarnessEntry(health: .live, detail: nil, updatedAt: now)]
        ))
        precondition(menuBar.statusHeaderTitle == "当前面板：DSH → GPT（最近请求）",
                     "expected live route header with evidence, got \(String(describing: menuBar.statusHeaderTitle))")

        // Effort + Evidence header & tooltip checks
        let (dshUltraModel, _) = SubscriptionPanelComposer.compose(
            harness: .dsh,
            signal: ActiveModelSignal(
                harness: .dsh,
                providerID: "dsh-codex-subscription",
                modelID: "gpt-5.4",
                source: "dsh-patch",
                observedAt: now,
                evidence: .configured,
                effort: "ultra"
            ),
            pools: routingPools,
            now: now
        )
        menuBar.update(status: MenuBarStatus(
            activeFrontmost: .dsh,
            lockedHarness: nil,
            displayedModel: dshUltraModel,
            accessibilityTrusted: true,
            harnessHealth: [.dsh: MenuBarHarnessEntry(health: .live, detail: nil, updatedAt: now)]
        ))
        precondition(menuBar.statusHeaderTitle == "当前面板：DSH → GPT · ultra（配置）",
                     "expected effort+evidence route header, got \(String(describing: menuBar.statusHeaderTitle))")
        precondition(menuBar.statusBarToolTip.contains("DSH → GPT · ultra（配置）"),
                     "expected tooltip with effort+evidence, got \(menuBar.statusBarToolTip)")

        let (zcodeDbGoModel, _) = SubscriptionPanelComposer.compose(
            harness: .zcode,
            signal: ActiveModelSignal(
                harness: .zcode,
                providerID: "go",
                modelID: "glm-5",
                source: "zcode-db",
                observedAt: now,
                evidence: .recentRequest,
                effort: "high"
            ),
            pools: routingPools,
            now: now
        )
        menuBar.update(status: MenuBarStatus(
            activeFrontmost: .zcode,
            lockedHarness: nil,
            displayedModel: zcodeDbGoModel,
            accessibilityTrusted: false,
            harnessHealth: [.zcode: MenuBarHarnessEntry(health: .live, detail: nil, updatedAt: now)]
        ))
        precondition(menuBar.statusHeaderTitle == "当前面板：ZCode → Go · high（最近请求）",
                     "expected ZCode Go effort+evidence header, got \(String(describing: menuBar.statusHeaderTitle))")

        menuBar.update(status: MenuBarStatus(
            activeFrontmost: .claude,
            lockedHarness: .antigravity,
            displayedModel: agy3pModel,
            accessibilityTrusted: true,
            harnessHealth: [.antigravity: MenuBarHarnessEntry(health: .live, detail: nil, updatedAt: now)]
        ))
        precondition(menuBar.statusHeaderTitle == "当前面板：AGY → 3P（最近请求 · 已锁定 · 前台: Claude）",
                     "expected locked route header, got \(String(describing: menuBar.statusHeaderTitle))")

        menuBar.update(status: MenuBarStatus(
            activeFrontmost: .claude,
            lockedHarness: nil,
            displayedModel: claudeGlmModel,
            accessibilityTrusted: true,
            harnessHealth: [.claude: MenuBarHarnessEntry(health: .live, detail: nil, updatedAt: now)]
        ))
        precondition(menuBar.statusHeaderTitle == "当前面板：Claude → GLM（最近请求）",
                     "expected Claude route header, got \(String(describing: menuBar.statusHeaderTitle))")

        precondition(selectedLocks.isEmpty)

        print("Native AppKit multi-harness rendering & MenuBar smoke: PASS (16 @2x PNGs written to \(directory.path))")
    }

    @MainActor static func assertStackedIdentityFits(title: String, subtitleTag: String) {
        let layout = TouchBarPanelRenderer.stackedIdentityLayout(title: title, subtitleTag: subtitleTag)
        let maxAllowedX = TouchBarMetrics.leftDividerX - TouchBarMetrics.identityDividerMinClearance
        precondition(
            layout.titleRect.minX >= 10.5 && layout.titleRect.maxX <= maxAllowedX,
            "stacked title rect violates divider clearance: \(title) rect=\(layout.titleRect)"
        )
        precondition(
            layout.measuredTitleWidth <= layout.titleRect.width,
            "stacked title overflow: \(title) is \(layout.measuredTitleWidth)pt > \(layout.titleRect.width)pt"
        )
        precondition(
            layout.titleRect.minX + layout.measuredTitleWidth <= maxAllowedX,
            "stacked title text violates divider clearance: \(title) maxX=\(layout.titleRect.minX + layout.measuredTitleWidth)"
        )
        precondition(
            layout.pillRect.minX >= 10.5 && layout.pillRect.maxX <= maxAllowedX,
            "subtitle pill violates >=4pt divider clearance: \(title)+\(subtitleTag) pillRect=\(layout.pillRect)"
        )
        let tagWidth = ceil(
            (subtitleTag as NSString).size(withAttributes: [.font: TouchBarTypography.subtitleTag]).width
        )
        precondition(
            tagWidth <= layout.tagTextRect.width,
            "subtitle tag text overflow inside pill: \(subtitleTag) is \(tagWidth)pt > \(layout.tagTextRect.width)pt"
        )
        precondition(
            layout.titleRect.maxY <= layout.pillRect.minY + 0.5,
            "stacked title overlaps subtitle pill: titleMaxY=\(layout.titleRect.maxY) pillMinY=\(layout.pillRect.minY)"
        )
        precondition(
            layout.titleRect.minY >= 0 && layout.pillRect.maxY <= TouchBarMetrics.canvasSize.height - 1.5,
            "stacked identity vertically out of bounds: title=\(layout.titleRect) pill=\(layout.pillRect)"
        )
    }

    @MainActor static func assertSummaryFits(_ value: String) {
        let size = (value as NSString).size(withAttributes: [.font: TouchBarTypography.summary])
        precondition(size.width <= TouchBarMetrics.summaryWidth && size.height <= TouchBarMetrics.rowHeight,
                     "summary row must fit: \(value) is \(size)")
    }

    @MainActor static func assertEffortBadgeFits(badge: String, summary1: String, summary2: String) {
        let layout = TouchBarPanelRenderer.detailEffortBadgeLayout(badge: badge)
        let rightLimit = TouchBarMetrics.summaryX + TouchBarMetrics.summaryWidth
        precondition(layout.pillRect.maxX <= rightLimit + 0.01,
                     "effort pill exceeds summary bay right bound: \(layout.pillRect)")
        precondition(layout.pillRect.minY >= 1.5 && layout.pillRect.maxY <= TouchBarMetrics.canvasSize.height - 1.5,
                     "effort pill vertically out of bounds: \(layout.pillRect)")
        precondition(layout.measuredTextWidth <= layout.textRect.width + 0.5,
                     "effort pill text overflow: \(layout.label) is \(layout.measuredTextWidth)pt > \(layout.textRect.width)pt")
        precondition(TouchBarMetrics.summaryX + layout.summaryMaxWidth + TouchBarMetrics.effortPillSummaryGap <= layout.pillRect.minX + 0.01,
                     "effort pill overlaps summary column: \(layout)")
        let s1Width = (summary1 as NSString).size(withAttributes: [.font: TouchBarTypography.summary]).width
        let s2Width = (summary2 as NSString).size(withAttributes: [.font: TouchBarTypography.summary]).width
        precondition(s1Width <= layout.summaryMaxWidth && s2Width <= layout.summaryMaxWidth,
                     "detail summary overlaps effort pill (\(layout.label)): s1=\(s1Width) s2=\(s2Width) max=\(layout.summaryMaxWidth)")
    }

    @MainActor static func assertDetailColumnsFit(_ model: TouchBarPanelModel) {
        let entries = Array(model.details.prefix(TouchBarMetrics.maxDetailColumns))
        precondition(!entries.isEmpty, "detail entries must not be empty for \(model.title)")
        let totalGap = CGFloat(max(0, entries.count - 1)) * TouchBarMetrics.detailColumnGap
        let colWidth = floor((TouchBarMetrics.detailZoneWidth - totalGap) / CGFloat(entries.count))
        let innerWidth = colWidth - TouchBarMetrics.detailCellHorizontalPadding * 2
        for entry in entries {
            let titleWidth = (entry.title as NSString).size(withAttributes: [.font: TouchBarTypography.detailTitle]).width
            let valueWidth = (entry.value as NSString).size(withAttributes: [.font: TouchBarTypography.detailValue]).width
            if entry.subtitle.isEmpty {
                precondition(titleWidth <= innerWidth, "detail title overflow: \(entry.title) is \(titleWidth)pt > \(innerWidth)pt")
                precondition(valueWidth <= innerWidth, "detail value overflow: \(entry.value) is \(valueWidth)pt > \(innerWidth)pt")
            } else {
                let subtitleWidth = (entry.subtitle as NSString).size(withAttributes: [.font: TouchBarTypography.detailSubtitle]).width
                precondition(titleWidth + valueWidth + 4 <= innerWidth,
                             "detail header overflow: \(entry.title) + \(entry.value) is \(titleWidth + valueWidth + 4)pt > \(innerWidth)pt")
                precondition(subtitleWidth <= innerWidth,
                             "detail subtitle overflow: \(entry.subtitle) is \(subtitleWidth)pt > \(innerWidth)pt")
            }
        }
    }

    @MainActor static func assertPanelFits(_ model: TouchBarPanelModel) {
        if let tag = model.subtitleTag?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty {
            assertStackedIdentityFits(title: model.title, subtitleTag: tag)
        } else {
            let titleFont = model.title.count >= 5 ? TouchBarTypography.compactTitle : TouchBarTypography.title
            let titleSize = (model.title as NSString).size(withAttributes: [.font: titleFont])
            precondition(titleSize.width <= TouchBarMetrics.titleRect.width,
                         "title must fit in left identity zone: \(model.title) is \(titleSize.width)pt")
        }
        assertSummaryFits(model.summaryRow1)
        assertSummaryFits(model.summaryRow2)
        assertSummaryFits(model.detailSummary1)
        assertSummaryFits(model.detailSummary2)
        for row in [model.row1, model.row2] {
            switch row {
            case let .quotaBar(label, _, _, _):
                let size = (label as NSString).size(withAttributes: [.font: TouchBarTypography.label])
                precondition(size.width <= TouchBarMetrics.labelWidth, "quota label overflow: \(label) is \(size.width)pt")
            case let .tickets(label, _, _):
                let size = (label as NSString).size(withAttributes: [.font: TouchBarTypography.label])
                precondition(size.width <= TouchBarMetrics.labelWidth, "ticket label overflow: \(label) is \(size.width)pt")
            case let .metricBar(label, _, primary, secondary):
                let labelSize = (label as NSString).size(withAttributes: [.font: TouchBarTypography.label])
                precondition(labelSize.width <= TouchBarMetrics.labelWidth, "metric label overflow: \(label) is \(labelSize.width)pt")
                let primarySize = (primary as NSString).size(withAttributes: [.font: TouchBarTypography.metricPrimary])
                precondition(primarySize.width <= TouchBarMetrics.metricPrimaryWidth,
                             "metric primary overflow: \(primary) is \(primarySize.width)pt")
                let secondarySize = (secondary as NSString).size(withAttributes: [.font: TouchBarTypography.metricSecondary])
                precondition(secondarySize.width <= TouchBarMetrics.metricSecondaryWidth,
                             "metric secondary overflow: \(secondary) is \(secondarySize.width)pt")
            }
        }
    }

    @MainActor @discardableResult
    static func renderRetina(_ view: NSView, to url: URL) throws -> NSBitmapImageRep {
        let scale = 2
        let width = Int(view.bounds.width) * scale
        let height = Int(view.bounds.height) * scale
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { fatalError("bitmap unavailable") }
        rep.size = view.bounds.size

        view.layoutSubtreeIfNeeded()
        NSGraphicsContext.saveGraphicsState()
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { fatalError("graphics context unavailable") }
        NSGraphicsContext.current = context
        context.shouldAntialias = true
        context.imageInterpolation = .high

        NSColor.black.setFill()
        view.bounds.fill()
        view.displayIgnoringOpacity(view.bounds, in: context)

        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.representation(using: .png, properties: [:]) else { fatalError("PNG unavailable") }
        try data.write(to: url)
        return rep
    }
}
