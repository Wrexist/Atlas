import SwiftUI

/// Chat surface for the on-demand peptide research assistant. Backed by
/// `AIResearchService` (Anthropic Messages API via the configured
/// proxy) with substring-RAG over the bundled peptide database for
/// citation-grounded answers.
///
/// Pro-gated entry point: surfaced from `PeptideListView` and from a
/// floating action button on Home for users with `storeService.isProUser`.
/// Free tier sees the upsell sheet.
///
/// With a `brief` the same chat changes topic: the Meals tab's "Ask the
/// diet coach" attaches a 7-day nutrition summary, the Biology tab's "Ask
/// Atlas" the Biological Age and its signals. The summary rides along in
/// the system prompt and the copy and starter prompts follow the topic.
struct AIResearchView: View {
    /// Nil for the research chat.
    var brief: AIResearchService.Brief?

    @Environment(\.dismiss) private var dismiss
    @Environment(DataStore.self) private var dataStore
    @State private var input: String = ""
    @State private var isStreaming = false
    @State private var errorText: String?
    @State private var errorTitle = String(localized: "Couldn't reach the assistant")
    /// False when re-sending can't help (daily limit, rejected build), so
    /// the alert offers no Retry.
    @State private var errorRetryable = true
    /// In-flight Anthropic request. Cancelled on send (so a new
    /// question doesn't double-bill) and on disappear (closing the
    /// chat sheet shouldn't keep a 30s call alive against the
    /// proxy quota).
    @State private var inflight: Task<Void, Never>?
    /// Incremented on every `send()`. A stream task only clears
    /// `isStreaming` if its generation still matches — otherwise a
    /// cancelled task's `defer` would flip the flag false while a
    /// newer stream is still running.
    @State private var streamGeneration = 0
    /// The last prompt that hit an error, kept around so the Retry button on
    /// the alert can re-send it without making the user retype.
    @State private var lastFailedPrompt: String?
    @State private var transcript: [AIResearchService.Turn] = []
    @State private var showConsent = false
    /// True while the transcript is scrolled to (or near) its end. Streamed
    /// chunks only auto-follow then, so scrolling up to re-read an earlier
    /// answer isn't yanked back down on every token.
    @State private var isPinnedToBottom = true
    /// Bumped on each send, for the send haptic.
    @State private var sendCount = 0
    @FocusState private var inputFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                disclaimer
                transcriptScroll
                composer
            }
            .background(AppColor.background.ignoresSafeArea())
            .navigationTitle("Ask Winday")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        startNewChat()
                    } label: {
                        Label("New chat", systemImage: "square.and.pencil")
                    }
                    .disabled(transcript.isEmpty)
                }
            }
            .appSensoryFeedback(.impact(weight: .light), trigger: sendCount)
            .onDisappear {
                // Stop any in-flight Anthropic call when the sheet
                // closes — otherwise a 30-second response keeps
                // billing the proxy for a question the user
                // abandoned.
                inflight?.cancel()
                inflight = nil
            }
            .sheet(isPresented: $showConsent, onDismiss: sendIfConsented) {
                consentSheet
                    .liquidGlassPresentation()
            }
            .alert(
                errorTitle,
                isPresented: Binding(
                    get: { errorText != nil },
                    set: { if !$0 { errorText = nil } }
                )
            ) {
                if let prompt = lastFailedPrompt, errorRetryable {
                    Button("Retry") {
                        errorText = nil
                        lastFailedPrompt = nil
                        input = prompt
                        send()
                    }
                }
                Button("Dismiss", role: .cancel) {
                    // The unanswered question left the transcript; hand it
                    // back to the composer rather than losing it.
                    if let prompt = lastFailedPrompt { input = prompt }
                    lastFailedPrompt = nil
                }
            } message: {
                Text(errorText ?? "Something went wrong reaching Ask Winday. Check your connection and try again.")
            }
        }
        .presentationSizing(.page)
        // A stray swipe would throw away the whole conversation; with
        // one under way, closing goes through Done.
        .interactiveDismissDisabled(!transcript.isEmpty)
    }

    // MARK: - Disclaimer

    private var disclaimer: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: "info.circle")
                .font(AppFont.scaled(11, weight: .semibold))
            Text("Educational only. Not medical advice.")
                .font(AppFont.caption2)
            Spacer(minLength: 0)
        }
        .foregroundStyle(AppColor.textTertiary)
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.xs)
        .background {
            Rectangle()
                .fill(AppColor.surfaceSecondary.opacity(0.4))
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(AppColor.glassBorder)
                        .frame(height: 0.5)
                }
        }
    }

    // MARK: - Transcript

    private var transcriptScroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.md) {
                    if transcript.isEmpty {
                        emptyState
                            .padding(.top, Spacing.xl)
                    } else {
                        ForEach(transcript) { turn in
                            TurnBubble(turn: turn, isStreaming: isStreaming && turn.id == transcript.last?.id)
                                .id(turn.id)
                                .transition(.asymmetric(
                                    insertion: .move(edge: .bottom).combined(with: .opacity),
                                    removal: .opacity
                                ))
                        }
                    }
                }
                .appAnimation(AppAnimation.springSnappy, value: transcript.count)
                .padding(Spacing.lg)
                // iPad cap so chat bubbles don't stretch into an
                // unreadably wide column (Phase 5.8 partial).
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            // Short threads and the empty state sit at the top; a long
            // thread opens on, and follows, its newest turn.
            .defaultScrollAnchor(.top, for: .alignment)
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.containerSize.height
                    >= geometry.contentSize.height - Spacing.xxxxl
            } action: { _, pinned in
                isPinnedToBottom = pinned
            }
            .onChange(of: transcript.count) { _, _ in
                // A new turn is the user's own send: always bring it in.
                guard let last = transcript.last else { return }
                AppAnimation.with(AppAnimation.fadeIn) {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            }
            // Follow the streaming text — chunks grow the last turn without
            // changing `transcript.count` — but only while the reader is
            // already at the bottom.
            .onChange(of: transcript.last?.content) { _, _ in
                guard isPinnedToBottom, let last = transcript.last else { return }
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }


    private var hasConsent: Bool {
        AIDataConsent.allowsSend(attaching: brief?.topic)
    }

    @ViewBuilder
    private var consentSheet: some View {
        switch brief?.topic {
        case .nutrition:
            AIConsentSheet(
                whatIsSent: "Your messages in this chat, plus a 7-day nutrition summary: your targets, average intake, protein days and weight trend. It also includes what is in your Winday fridge and when it goes off.",
                grant: AIDataConsent.grantCoachSummary
            )
        case .biology:
            AIConsentSheet(
                whatIsSent: "Your messages in this chat, plus a summary of your Biological Age: the estimate, its trend, and the signals behind it, such as HRV, resting heart rate, sleep, steps, cardio fitness and weight. It also includes your latest lab results with their reference ranges, your waist measurement, the day of your training period and your diet phase, this week's day results, habits, weekly plan and weight change, the e1RM of your most-trained lift, summaries of your overnight vitals (breathing rate, blood oxygen, wrist temperature), sleep, daylight, heart rate, movement, training load and stress, patterns between your habits and recovery, and your last two weeks of check-in moods, health journal notes and Apple Health moods. Your weekly summary also sends how your week went for sleep, overnight HRV, resting heart rate, training load, stress, weight change and one recovery pattern.",
                grant: AIDataConsent.grantBiologySummary
            )
        case nil:
            AIConsentSheet(whatIsSent: "Your messages in this chat, including earlier ones in the conversation.")
        }
    }

    private var emptyStateTitle: LocalizedStringKey {
        switch brief?.topic {
        case .nutrition: "Review your week of eating with the coach."
        case .biology:   "Ask what's moving your Biological Age."
        case nil:        "Ask about training, nutrition, recovery, or a compound you track."
        }
    }

    private var emptyStateMessage: LocalizedStringKey {
        switch brief?.topic {
        case .nutrition:
            "The coach sees your targets and plan, average intake and protein days from the last 7 days, your weight trend and estimated maintenance, and what is in your fridge — not your individual meals."
        case .biology:
            "Winday sees your Biological Age, its 90-day trend, the 30-day readings behind it, summaries of your overnight vitals, sleep, heart and movement, your latest lab results, waist, training period and diet phase, this week's day results, habits, plan, weight change and most-trained lift, today's plan, food so far and supplements, and your last two weeks of check-in moods, journal notes and Apple Health moods — not your raw Health data."
        case nil:
            "Mention a compound by name and the assistant will pull half-life, dosage range, mechanism, and citations from Winday's compound library before answering."
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text(emptyStateTitle)
                .font(AppFont.title2)
                .foregroundStyle(AppColor.textPrimary)
            Text(emptyStateMessage)
                .font(AppFont.subheadline)
                .foregroundStyle(AppColor.textSecondary)

            VStack(alignment: .leading, spacing: Spacing.sm) {
                ForEach(Array(suggestedPrompts.enumerated()), id: \.element) { index, prompt in
                    Button {
                        input = prompt
                        send()
                    } label: {
                        HStack(spacing: Spacing.sm) {
                            Image(systemName: "sparkles")
                                .font(AppFont.scaled(13, weight: .semibold))
                                .foregroundStyle(AppColor.accentLight)
                                .accessibilityHidden(true)
                            Text(prompt)
                                .font(AppFont.subheadline)
                                .foregroundStyle(AppColor.textPrimary)
                            Spacer(minLength: 0)
                        }
                        .padding(Spacing.md)
                        .insetRowBackground(cornerRadius: Spacing.smallCornerRadius)
                    }
                    .buttonStyle(ScalePressStyle(pressedScale: 0.98))
                    .staggeredAppear(index: index)
                }
            }
            .padding(.top, Spacing.md)
        }
    }

    // MARK: - Composer

    private var composer: some View {
        HStack(spacing: Spacing.sm) {
            GlassTextField(
                placeholder: composerPlaceholder,
                text: $input,
                icon: nil,
                axis: .vertical,
                focus: $inputFocused
            )
            .lineLimit(1...5)

            // Doubles as Stop while an answer streams, so a long reply can
            // be cut short without closing the sheet.
            Button {
                if isStreaming {
                    inflight?.cancel()
                } else {
                    send()
                }
            } label: {
                Image(systemName: isStreaming ? "stop.circle.fill" : "arrow.up.circle.fill")
                    .font(AppFont.scaled(32, weight: .semibold, relativeTo: .title2))
                    .foregroundStyle(isStreaming || canSend ? AppColor.accentPrimary : AppColor.textTertiary)
                    .contentTransition(.symbolEffect(.replace))
                    .minimumHitArea()
            }
            .buttonStyle(ScalePressStyle(pressedScale: 0.9))
            .disabled(!isStreaming && !canSend)
            .accessibilityLabel(isStreaming ? "Stop answer" : "Send question")
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.sm)
        .background { GlassBarBackground() }
        .overlay(alignment: .top) {
            Rectangle().fill(AppColor.glassBorder).frame(height: 0.5)
        }
    }

    private var composerPlaceholder: LocalizedStringKey {
        switch brief?.topic {
        case .nutrition: "Ask about your eating this week…"
        case .biology:   "Ask about your Biological Age…"
        case nil:        "Ask about a compound, protocol, or study…"
        }
    }

    private var canSend: Bool {
        !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isStreaming
    }

    private func send() {
        let prompt = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, !isStreaming else { return }
        // Nothing leaves the device until the user has agreed to share it
        // with Anthropic — and an attached summary needs its own consent
        // even when the research chat was already allowed. The prompt stays in
        // `input` so it sends as soon as they tap Allow.
        guard hasConsent else {
            input = prompt
            showConsent = true
            return
        }

        sendCount += 1
        let userTurn = AIResearchService.Turn(role: .user, content: prompt)
        transcript.append(userTurn)
        input = ""
        isStreaming = true
        streamGeneration += 1
        let generation = streamGeneration

        let priorHistory = Array(transcript.dropLast()) // exclude the user turn we just appended
        let database = dataStore.peptideDatabase
        let attached = brief.flatMap { AIDataConsent.allowsSend(attaching: $0.topic) ? $0 : nil }

        // Empty assistant turn — the reply lands in this turn's content,
        // and until then the bubble shows the typing indicator.
        let assistantTurn = AIResearchService.Turn(role: .assistant, content: "")
        transcript.append(assistantTurn)

        // Cancel any in-flight stream from a previous question so the
        // user can fire off a new prompt without waiting and without
        // having stale tokens land in the new bubble (main-side fix).
        inflight?.cancel()
        inflight = Task { @MainActor in
            // Only clear isStreaming if this is still the current
            // stream — a superseding send() owns the flag otherwise.
            defer { if generation == streamGeneration { isStreaming = false } }
            let stream = AIResearchService.shared.replyStream(
                history: priorHistory,
                newUserPrompt: prompt,
                in: database,
                brief: attached
            )
            do {
                for try await chunk in stream {
                    guard !Task.isCancelled else { break }
                    if let idx = transcript.lastIndex(where: { $0.id == assistantTurn.id }) {
                        transcript[idx].content.append(chunk)
                    }
                }
                // A cancelled stream ends the loop without throwing, so
                // Stop must be told apart from an empty reply here.
                if Task.isCancelled {
                    removeIfUnanswered(userTurn, assistantTurn)
                    return
                }
                // Empty stream (proxy returned 200 but nothing parseable)
                // — surface a friendly error instead of leaving a blank
                // bubble sitting in the transcript.
                if removeIfUnanswered(userTurn, assistantTurn) {
                    present(AIResearchService.ChatError.invalidResponse, for: prompt)
                } else {
                    // Focus stays on the composer, so tell VoiceOver the
                    // answer is in rather than leaving it to hunt.
                    AccessibilityNotification.Announcement(String(localized: "Assistant answered")).post()
                }
            } catch is CancellationError {
                // User stopped, fired a new question or closed the sheet
                // — drop the unanswered exchange silently, no alert.
                removeIfUnanswered(userTurn, assistantTurn)
            } catch {
                // Drop the unanswered exchange before showing the alert so
                // the user doesn't see a half-rendered assistant bubble,
                // and Retry doesn't stack a second copy of the question.
                removeIfUnanswered(userTurn, assistantTurn)
                present(error, for: prompt)
                Haptics.error()
            }
        }
    }

    /// Titles the alert and decides whether Retry is offered from the
    /// error's case; the prompt is kept either way so Dismiss hands it
    /// back to the composer.
    private func present(_ error: Error, for prompt: String) {
        let chatError = error as? AIResearchService.ChatError
        errorTitle = chatError?.alertTitle ?? String(localized: "Couldn't reach the assistant")
        errorRetryable = chatError?.isRetryable ?? true
        errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        lastFailedPrompt = prompt
    }

    /// Removes the question and its reply placeholder when no reply text
    /// arrived, so no unanswered user turn lingers in the transcript or
    /// in the history sent with the next question. Returns true if removed.
    @discardableResult
    private func removeIfUnanswered(
        _ userTurn: AIResearchService.Turn,
        _ assistantTurn: AIResearchService.Turn
    ) -> Bool {
        guard let idx = transcript.lastIndex(where: { $0.id == assistantTurn.id }),
              transcript[idx].content.isEmpty
        else { return false }
        transcript.removeAll { $0.id == assistantTurn.id || $0.id == userTurn.id }
        return true
    }

    private func sendIfConsented() {
        if hasConsent { send() }
    }

    private func startNewChat() {
        inflight?.cancel()
        inflight = nil
        AppAnimation.with(AppAnimation.springSnappy) {
            transcript = []
        }
        input = ""
    }

    private var suggestedPrompts: [String] {
        switch brief?.topic {
        case .nutrition: Self.coachPrompts
        case .biology:   Self.biologyPrompts
        case nil:        Self.researchPrompts
        }
    }

    private static let researchPrompts: [String] = [
        String(localized: "How does sleep affect HRV recovery?"),
        String(localized: "How much protein do I need for hypertrophy?"),
        String(localized: "What does the research say about BPC-157 half-life?"),
    ]

    private static let biologyPrompts: [String] = [
        String(localized: "What's driving my Biological Age?"),
        String(localized: "Which one change would lower it the most?"),
        String(localized: "How has it moved over the last 90 days?"),
        String(localized: "What patterns do you see in my journal?"),
    ]

    private static let coachPrompts: [String] = [
        String(localized: "How did my week go against my targets?"),
        String(localized: "How can I hit my protein target more often?"),
        String(localized: "What simple swaps would keep me within my calories?"),
    ]
}

// MARK: - Bubble

private struct TurnBubble: View {
    let turn: AIResearchService.Turn
    /// True while this turn's reply is still streaming. Until the first
    /// token lands the bubble carries the typing indicator instead of
    /// rendering as an empty rounded rect.
    var isStreaming = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            message
            if turn.role == .assistant && !isStreaming {
                ShoppingMentionsButton(answer: turn.content)
                    .padding(.leading, 24 + Spacing.sm)
            }
        }
    }

    private var message: some View {
        HStack(alignment: .top) {
            if turn.role == .assistant {
                IconTile("sparkles", size: 24, silhouette: .circle)
                    .accessibilityHidden(true)
            } else {
                Spacer(minLength: Spacing.xl)
            }

            bubbleContent
                .padding(Spacing.md)
                // The user's own turns take the tinted glass so the two
                // speakers read apart at a glance.
                .glassSurface(cornerRadius: Spacing.cardCornerRadius, tinted: turn.role == .user)
                .frame(maxWidth: .infinity, alignment: turn.role == .user ? .trailing : .leading)

            if turn.role == .user {
                Image(systemName: "person.fill")
                    .font(AppFont.scaled(11, weight: .bold))
                    .foregroundStyle(AppColor.textSecondary)
                    .frame(width: 24, height: 24)
                    .background {
                        Circle().fill(AppColor.surfaceElevated)
                    }
                    .accessibilityHidden(true)
            } else {
                Spacer(minLength: Spacing.xl)
            }
        }
        // One stop per turn that says who is speaking.
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel)
    }

    private var accessibilityLabel: String {
        if isStreaming && turn.content.isEmpty {
            return String(localized: "Assistant is typing")
        }
        let speaker = turn.role == .user ? String(localized: "You") : String(localized: "Assistant")
        // The rendered text, so VoiceOver doesn't read the Markdown syntax.
        return "\(speaker): \(String(renderedContent.characters))"
    }

    /// Claude answers in Markdown; render inline emphasis, code and links
    /// rather than printing the `**` and `[](…)` syntax. Falls back to the
    /// raw text if it doesn't parse.
    private var renderedContent: AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        return (try? AttributedString(markdown: turn.content, options: options))
            ?? AttributedString(turn.content)
    }

    @ViewBuilder
    private var bubbleContent: some View {
        if isStreaming && turn.content.isEmpty {
            TypingIndicator()
        } else {
            Text(renderedContent)
                .font(AppFont.body)
                .foregroundStyle(AppColor.textPrimary)
                .tint(AppColor.accentLight)
                .textSelection(.enabled)
        }
    }
}

/// Under an answer that names foods: puts them on the shopping list,
/// after checking what's already on it. Absent when no food is named.
private struct ShoppingMentionsButton: View {
    let answer: String

    @Environment(\.locale) private var locale
    @State private var mentions: [FoodMentionEngine.Mention] = []
    @State private var showsSheet = false
    @State private var isAdded = false

    var body: some View {
        Group {
            if !mentions.isEmpty {
                Button {
                    showsSheet = true
                } label: {
                    Label {
                        if isAdded {
                            Text("On your shopping list")
                        } else if mentions.count == 1 {
                            Text("Add 1 food to shopping list")
                        } else {
                            Text("Add \(mentions.count) foods to shopping list")
                        }
                    } icon: {
                        Image(systemName: isAdded ? "checkmark.circle.fill" : "cart.fill.badge.plus")
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .font(AppFont.chipText)
                    .foregroundStyle(isAdded ? AppColor.success : AppColor.accentLight)
                    .padding(.horizontal, Spacing.md)
                    .padding(.vertical, Spacing.sm)
                    .glassControl(.capsule)
                    .minimumHitArea()
                }
                .buttonStyle(ScalePressStyle(pressedScale: 0.96))
                .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .leading)))
            }
        }
        .task(id: answer) {
            let found = FoodMentionEngine.mentions(in: answer, locale: locale)
            AppAnimation.with(AppAnimation.fadeIn) { mentions = found }
        }
        .sheet(isPresented: $showsSheet) {
            AddToShoppingSheet(mentions: mentions) {
                AppAnimation.with(AppAnimation.springSnappy) { isAdded = true }
            }
            .liquidGlassPresentation(detents: [.medium, .large])
        }
    }
}

/// Three dots that pulse in turn while the first token is on its way.
/// Static under Reduce Motion.
private struct TypingIndicator: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(0..<3, id: \.self) { index in
                dot(index)
            }
        }
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Assistant is typing")
    }

    @ViewBuilder
    private func dot(_ index: Int) -> some View {
        let circle = Circle()
            .fill(AppColor.textSecondary)
            .frame(width: 6, height: 6)
        if reduceMotion {
            circle
        } else {
            circle.phaseAnimator([0, 1, 2]) { view, phase in
                view
                    .scaleEffect(phase == index ? 1.3 : 1)
                    .opacity(phase == index ? 1 : 0.4)
            } animation: { _ in
                AppAnimation.quick
            }
        }
    }
}
