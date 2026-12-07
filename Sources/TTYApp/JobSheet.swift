import AppKit
import TTYSchedule

/// The New job sheet: what to do, who does it, and when. Everything else --
/// the name, the folder, a worktree per run, what a run may do, the cron
/// line, catching up after sleep -- waits under Advanced settings with its
/// defaults summed up in one line.
///
/// It writes the job's file and nothing else; the scheduler reads the file
/// back, the same path a hand edit takes.
@MainActor
final class JobSheet: NSObject, NSTextViewDelegate, NSTextFieldDelegate {
    private let scheduler: JobScheduler
    private let original: Job?
    private let defaultFolder: String
    private var retainSelf: JobSheet?
    private let panel: NSPanel

    // The simple choices.
    private let prompt = NSTextView()
    private let agentControl = NSSegmentedControl()
    private let model = NSPopUpButton()
    private let when = NSSegmentedControl(
        labels: ["Once", "Every hour", "Every day", "Weekdays", "Every week"], trackingMode: .selectOne, target: nil,
        action: nil)
    private let day = NSPopUpButton()
    private let dayLabel = NSTextField(labelWithString: "on")
    private let time = NSDatePicker()
    private let timeLabel = NSTextField(labelWithString: "at")
    private let words = NSTextField(labelWithString: "")
    private let firstRun = NSTextField(labelWithString: "")
    /// Whether the chosen agent's CLI is signed in, said before scheduling
    /// rather than discovered by a run that cannot start.
    private let signIn = NSTextField(labelWithString: "")

    // Advanced.
    private let disclosure = NSButton()
    private let summary = NSTextField(labelWithString: "")
    private let advanced = NSStackView()
    private let name = NSTextField()
    private let folder = NSTextField()
    private let isolation = NSSegmentedControl(
        labels: ["This folder", "Its own worktree"], trackingMode: .selectOne, target: nil, action: nil)
    private let permission = NSSegmentedControl(
        labels: ["Read only", "Edit files", "Edit and run commands"], trackingMode: .selectOne, target: nil,
        action: nil)
    private let cron = NSTextField()
    private let cronNote = NSTextField(labelWithString: "")
    private let catchUp = NSButton(
        checkboxWithTitle: "If the Mac was asleep, run once when it wakes", target: nil, action: nil)
    private let problem = NSTextField(labelWithString: "")
    private let save = NSButton(title: "Schedule", target: nil, action: nil)

    private let agents = Agent.allCases
    private var nameEdited = false
    /// A cron line typed under Advanced, which wins over the choice above
    /// until a choice is clicked again.
    private var customCron: String?

    private init(scheduler: JobScheduler, editing job: Job?, folder: String) {
        self.scheduler = scheduler
        original = job
        defaultFolder = folder
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 400), styleMask: [.titled], backing: .buffered,
            defer: true)
        super.init()
        build()
        fill(from: job)
        update()
        checkSignIn()
    }

    /// Shows the sheet on `window`, for a new job or to edit one.
    static func present(on window: NSWindow, scheduler: JobScheduler, editing job: Job?, folder: String) {
        let sheet = JobSheet(scheduler: scheduler, editing: job, folder: folder)
        sheet.retainSelf = sheet
        window.beginSheet(sheet.panel) { _ in sheet.retainSelf = nil }
        sheet.panel.makeFirstResponder(sheet.prompt)
    }

    // MARK: - Building

    private func label(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text.uppercased())
        field.font = .systemFont(ofSize: 10.5, weight: .semibold)
        field.textColor = .secondaryLabelColor
        return field
    }

    private func note(_ field: NSTextField) -> NSTextField {
        field.font = .systemFont(ofSize: 11.5)
        field.textColor = .secondaryLabelColor
        field.lineBreakMode = .byTruncatingTail
        return field
    }

    private func row(_ views: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = spacing
        return stack
    }

    private func column(_ views: [NSView], spacing: CGFloat = 6) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        return stack
    }

    private func build() {
        let clock = NSImageView(
            image: PixelArt.image(
                PixelArt.clock(progress: 0.15),
                colours: [
                    "a": .tertiaryLabelColor, "b": .secondaryLabelColor, "c": .textBackgroundColor,
                    "d": .tertiaryLabelColor, "h": .controlAccentColor,
                ], pixel: 3))
        let heading = NSTextField(labelWithString: original == nil ? "New job" : "Edit job")
        heading.font = .systemFont(ofSize: 15, weight: .semibold)
        let subheading = note(
            NSTextField(
                labelWithString: "Tell an agent what to do and when. Each run opens as a tab you can come back to."))
        subheading.lineBreakMode = .byWordWrapping
        subheading.preferredMaxLayoutWidth = 400
        let header = row([clock, column([heading, subheading], spacing: 3)], spacing: 14)

        prompt.isRichText = false
        prompt.font = .systemFont(ofSize: 13)
        prompt.isAutomaticQuoteSubstitutionEnabled = false
        prompt.isAutomaticDashSubstitutionEnabled = false
        prompt.textContainerInset = NSSize(width: 4, height: 6)
        prompt.delegate = self
        prompt.setAccessibilityLabel("What should it do?")
        let scroll = NSScrollView()
        scroll.documentView = prompt
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        prompt.autoresizingMask = [.width]
        prompt.isVerticallyResizable = true
        prompt.textContainer?.widthTracksTextView = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 84).isActive = true
        scroll.widthAnchor.constraint(equalToConstant: 492).isActive = true

        agentControl.segmentCount = agents.count
        for (index, agent) in agents.enumerated() {
            agentControl.setLabel(agent.rawValue, forSegment: index)
            let found = agent.locate() != nil
            agentControl.setEnabled(found, forSegment: index)
            agentControl.setToolTip(found ? agent.displayName : "\(agent.displayName) was not found", forSegment: index)
        }
        agentControl.trackingMode = .selectOne
        agentControl.target = self
        agentControl.action = #selector(agentChanged)
        model.target = self
        model.action = #selector(changed)
        model.setAccessibilityLabel("Model")

        when.target = self
        when.action = #selector(whenChanged)
        for name in ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"] {
            day.addItem(withTitle: name)
        }
        day.target = self
        day.action = #selector(changed)
        time.datePickerStyle = .textFieldAndStepper
        time.datePickerElements = .hourMinute
        time.target = self
        time.action = #selector(changed)
        time.setAccessibilityLabel("Time")
        for field in [dayLabel, timeLabel] { _ = note(field) }
        _ = note(words)
        words.textColor = .labelColor
        _ = note(firstRun)
        _ = note(signIn)
        signIn.textColor = .systemOrange
        signIn.isHidden = true

        disclosure.setButtonType(.pushOnPushOff)
        disclosure.bezelStyle = .disclosure
        disclosure.title = ""
        disclosure.target = self
        disclosure.action = #selector(toggleAdvanced)
        disclosure.setAccessibilityLabel("Advanced settings")
        let advancedTitle = NSTextField(labelWithString: "Advanced settings")
        advancedTitle.font = .systemFont(ofSize: 12.5, weight: .semibold)
        let advancedClick = NSClickGestureRecognizer(target: self, action: #selector(toggleAdvancedByTitle))
        advancedTitle.addGestureRecognizer(advancedClick)
        _ = note(summary)

        name.placeholderString = "name"
        name.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        name.delegate = self
        name.widthAnchor.constraint(equalToConstant: 160).isActive = true
        folder.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        folder.delegate = self
        folder.widthAnchor.constraint(equalToConstant: 200).isActive = true
        let choose = NSButton(title: "Choose…", target: self, action: #selector(chooseFolder))
        isolation.target = self
        isolation.action = #selector(changed)
        permission.target = self
        permission.action = #selector(changed)
        cron.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        cron.delegate = self
        cron.widthAnchor.constraint(equalToConstant: 150).isActive = true
        cron.setAccessibilityLabel("Schedule as cron")
        _ = note(cronNote)
        catchUp.target = self
        catchUp.action = #selector(changed)
        let mayNote = note(NSTextField(labelWithString: "Anything more and the run waits for you, marked amber."))

        advanced.orientation = .vertical
        advanced.alignment = .leading
        advanced.spacing = 12
        for view in [
            row([column([label("Name"), name]), column([label("Folder"), row([folder, choose])])], spacing: 16),
            column([label("Each run"), isolation]),
            column([label("It may"), permission, mayNote]),
            column([label("Schedule as cron"), row([cron, cronNote])]),
            catchUp,
        ] as [NSView] {
            advanced.addArrangedSubview(view)
        }
        advanced.edgeInsets = NSEdgeInsets(top: 4, left: 24, bottom: 4, right: 0)
        advanced.isHidden = true

        problem.font = .systemFont(ofSize: 11.5)
        problem.textColor = .systemRed
        problem.lineBreakMode = .byTruncatingTail
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"
        save.target = self
        save.action = #selector(commit)
        save.keyEquivalent = "\r"
        save.title = original == nil ? "Schedule" : "Save"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let buttons = row([problem, spacer, cancel, save])
        buttons.translatesAutoresizingMaskIntoConstraints = false
        buttons.widthAnchor.constraint(equalToConstant: 492).isActive = true

        let content = column(
            [
                header,
                column([label("What should it do?"), scroll]),
                column([label("Who"), row([agentControl, model], spacing: 10), signIn]),
                column(
                    [
                        label("When"), when, row([dayLabel, day, timeLabel, time, words]),
                        firstRun,
                    ], spacing: 8),
                column([row([disclosure, column([advancedTitle, summary], spacing: 1)], spacing: 4), advanced]),
                buttons,
            ], spacing: 18)
        content.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 18, right: 24)
        content.translatesAutoresizingMaskIntoConstraints = false
        let host = NSView()
        host.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            content.topAnchor.constraint(equalTo: host.topAnchor),
            content.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
        panel.contentView = host
    }

    private func fill(from job: Job?) {
        let found = agents.firstIndex { $0.locate() != nil } ?? 0
        if let job {
            prompt.string = job.prompt
            agentControl.selectedSegment = agents.firstIndex(of: job.agent) ?? found
            name.stringValue = job.name
            nameEdited = true
            folder.stringValue = job.folder
            isolation.selectedSegment = Job.Isolation.allCases.firstIndex(of: job.isolation) ?? 0
            permission.selectedSegment = Job.Permission.allCases.firstIndex(of: job.permission) ?? 1
            catchUp.state = job.catchUp ? .on : .off
            fillModels(selecting: job.model)
            switch job.when {
            case .once(let moment):
                when.selectedSegment = 0
                time.dateValue = moment
            case .repeating(let schedule):
                if let simple = SimpleSchedule(cron: schedule.expression) {
                    choose(simple)
                } else {
                    when.selectedSegment = 2
                    customCron = schedule.expression
                    cron.stringValue = schedule.expression
                    showAdvanced(true)
                }
            }
        } else {
            agentControl.selectedSegment = found
            folder.stringValue = Self.abbreviate(defaultFolder)
            isolation.selectedSegment = 0
            permission.selectedSegment = 1
            catchUp.state = .on
            fillModels(selecting: nil)
            when.selectedSegment = 2
            time.dateValue =
                Calendar.autoupdatingCurrent.date(bySettingHour: 9, minute: 0, second: 0, of: Date()) ?? Date()
            day.selectItem(at: 5)
        }
    }

    private func choose(_ simple: SimpleSchedule) {
        let calendar = Calendar.autoupdatingCurrent
        func at(_ hour: Int, _ minute: Int) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
        }
        switch simple {
        case .hourly:
            when.selectedSegment = 1
        case .daily(let hour, let minute):
            when.selectedSegment = 2
            time.dateValue = at(hour, minute)
        case .weekdays(let hour, let minute):
            when.selectedSegment = 3
            time.dateValue = at(hour, minute)
        case .weekly(let weekday, let hour, let minute):
            when.selectedSegment = 4
            day.selectItem(at: weekday)
            time.dateValue = at(hour, minute)
        }
    }

    private func fillModels(selecting chosen: String?) {
        let agent = agents[max(0, agentControl.selectedSegment)]
        model.removeAllItems()
        model.addItem(withTitle: "default model")
        model.addItems(withTitles: agent.models)
        if let chosen {
            if !agent.models.contains(chosen) { model.addItem(withTitle: chosen) }
            model.selectItem(withTitle: chosen)
        }
    }

    // MARK: - What it says

    /// Once is a date, not a schedule; a cron line typed under Advanced
    /// says the job repeats.
    private var isOnce: Bool { customCron == nil && when.selectedSegment == 0 }

    /// The run-once moment, to the minute.
    private var moment: Date {
        let calendar = Calendar.autoupdatingCurrent
        return calendar.date(
            from: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: time.dateValue))
            ?? time.dateValue
    }

    /// The everyday schedule chosen above; Once reads as every day at its time.
    private var simple: SimpleSchedule {
        let calendar = Calendar.autoupdatingCurrent
        let parts = calendar.dateComponents([.hour, .minute], from: time.dateValue)
        let hour = parts.hour ?? 9
        let minute = parts.minute ?? 0
        switch when.selectedSegment {
        case 1: return .hourly
        case 3: return .weekdays(hour: hour, minute: minute)
        case 4: return .weekly(weekday: max(0, day.indexOfSelectedItem), hour: hour, minute: minute)
        default: return .daily(hour: hour, minute: minute)
        }
    }

    /// The job the sheet describes now, or why it cannot be saved.
    private func job() -> Result<Job, SheetProblem> {
        let text = prompt.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failure(.quiet) }
        let agent = agents[max(0, agentControl.selectedSegment)]
        let jobName = name.stringValue
        guard Job.isValidName(jobName) else {
            return .failure(.shown("A name is lower-case letters, digits and hyphens."))
        }
        if jobName != original?.name, scheduler.jobs.contains(where: { $0.name == jobName }) {
            return .failure(.shown("A job called “\(jobName)” exists already."))
        }
        let path = folder.stringValue.trimmingCharacters(in: .whitespaces)
        var isFolder: ObjCBool = false
        // The rule a run expands its folder by, so the folder checked here
        // is the one the run finds.
        let expanded = Job.expandingTilde(in: path)
        guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isFolder), isFolder.boolValue else {
            return .failure(.shown("That folder does not exist."))
        }
        let isolationChoice = Job.Isolation.allCases[max(0, isolation.selectedSegment)]
        if isolationChoice == .worktree, !Self.isInRepository(expanded) {
            return .failure(.shown("A worktree for each run needs the folder to be in a git repository."))
        }
        let when: Job.When
        if isOnce {
            guard moment > Date() else { return .failure(.shown("That time has passed.")) }
            when = .once(moment)
        } else {
            do { when = .repeating(try CronSchedule(customCron ?? simple.cron)) } catch {
                return .failure(.shown(error.description))
            }
        }
        let modelName = model.indexOfSelectedItem <= 0 ? nil : model.titleOfSelectedItem
        return .success(
            Job(
                name: jobName, prompt: text, agent: agent, model: modelName, when: when,
                folder: path, isolation: isolationChoice,
                permission: Job.Permission.allCases[max(0, permission.selectedSegment)], catchUp: catchUp.state == .on,
                paused: original?.paused ?? false))
    }

    private enum SheetProblem: Error {
        /// Nothing to say yet: the prompt is empty.
        case quiet
        case shown(String)
    }

    private func update() {
        if !nameEdited {
            name.stringValue = Job.suggestedName(for: prompt.string)
            var candidate = name.stringValue
            var index = 2
            while candidate != original?.name, scheduler.jobs.contains(where: { $0.name == candidate }) {
                candidate = name.stringValue + "-\(index)"
                index += 1
            }
            name.stringValue = candidate
        }
        let custom = customCron != nil
        let hourly = when.selectedSegment == 1
        let weekly = when.selectedSegment == 4
        when.isEnabled = true
        if custom { when.selectedSegment = -1 }
        time.datePickerElements = when.selectedSegment == 0 ? [.yearMonthDay, .hourMinute] : .hourMinute
        time.isHidden = custom || hourly
        timeLabel.isHidden = time.isHidden
        day.isHidden = custom || !weekly
        dayLabel.isHidden = day.isHidden
        words.stringValue = custom ? "Custom schedule, set under Advanced settings" : (hourly ? "on the hour" : "")
        if !custom, cron.currentEditor() == nil { cron.stringValue = isOnce ? "" : simple.cron }

        // What can be asked unattended is only what has been checked.
        let agent = agents[max(0, agentControl.selectedSegment)]
        permission.setEnabled(agent.checkedForRun, forSegment: 2)
        if !agent.checkedForRun, permission.selectedSegment == 2 { permission.selectedSegment = 1 }

        let line = customCron ?? simple.cron
        if isOnce {
            firstRun.stringValue = moment > Date() ? "Runs once: " + Self.format(moment) : ""
            cronNote.stringValue = "Once is a date. A cron line here makes the job repeat."
            cronNote.textColor = .secondaryLabelColor
        } else {
            switch catchCron(line) {
            case .success(let schedule):
                firstRun.stringValue = schedule.next(after: Date()).map { "First run: " + Self.format($0) } ?? ""
                cronNote.stringValue = custom ? "Replaces the choice above." : "Edit to write your own."
                cronNote.textColor = .secondaryLabelColor
            case .failure(let failure):
                firstRun.stringValue = ""
                cronNote.stringValue = failure.description
                cronNote.textColor = .systemRed
            }
        }
        let isolationWords = (isolation.label(forSegment: max(0, isolation.selectedSegment)) ?? "").lowercased()
        let permissionWords = (permission.label(forSegment: max(0, permission.selectedSegment)) ?? "").lowercased()
        summary.stringValue =
            [folder.stringValue, isolationWords, permissionWords].joined(separator: " · ")
            + (custom ? " · custom cron" : "")

        switch job() {
        case .success:
            problem.stringValue = ""
            save.isEnabled = true
        case .failure(.quiet):
            problem.stringValue = ""
            save.isEnabled = false
        case .failure(.shown(let message)):
            problem.stringValue = message
            save.isEnabled = false
        }
        let anyAgent = agents.contains { $0.locate() != nil }
        if !anyAgent {
            problem.stringValue = "No agent was found: install Claude Code, Codex or Gemini CLI."
            save.isEnabled = false
        }
    }

    /// Whether a folder is in a git repository: it, or a folder above it,
    /// holds `.git` -- a folder, or the file a worktree or submodule has.
    static func isInRepository(_ path: String) -> Bool {
        var url = URL(fileURLWithPath: path).standardizedFileURL
        while url.path != "/" {
            if FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path) { return true }
            url.deleteLastPathComponent()
        }
        return false
    }

    /// Asks the chosen agent's CLI whether it is signed in, and says so only
    /// when it is not: a sheet with nothing wrong shows nothing.
    private func checkSignIn() {
        let agent = agents[max(0, agentControl.selectedSegment)]
        signIn.isHidden = true
        guard agent.locate() != nil else { return }
        scheduler.checkLogin(agent) { [weak self] login in
            guard let self, self.agents[max(0, self.agentControl.selectedSegment)] == agent else { return }
            self.signIn.isHidden = login != .signedOut
            let fix = agent.signInCommand.map { " Sign in with \($0) in a terminal first." } ?? ""
            self.signIn.stringValue = "\(agent.displayName) is not signed in, so a run would not start.\(fix)"
        }
    }

    private func catchCron(_ line: String) -> Result<CronSchedule, CronSchedule.Failure> {
        do { return .success(try CronSchedule(line)) } catch { return .failure(error) }
    }

    /// "today at 9:00 AM", "Wed 2 Dec at 09:00": the user's own clock.
    static func format(_ date: Date) -> String {
        let time = DateFormatter()
        time.setLocalizedDateFormatFromTemplate("jmm")
        if Calendar.autoupdatingCurrent.isDateInToday(date) { return "today at " + time.string(from: date) }
        let day = DateFormatter()
        day.setLocalizedDateFormatFromTemplate("EEEdMMM")
        return day.string(from: date) + " at " + time.string(from: date)
    }

    static func abbreviate(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    // MARK: - Actions

    @objc private func changed() { update() }

    @objc private func agentChanged() {
        fillModels(selecting: nil)
        update()
        checkSignIn()
    }

    @objc private func whenChanged() {
        customCron = nil
        update()
    }

    @objc private func toggleAdvanced() { showAdvanced(disclosure.state == .on) }

    @objc private func toggleAdvancedByTitle() { showAdvanced(advanced.isHidden) }

    private func showAdvanced(_ shown: Bool) {
        disclosure.state = shown ? .on : .off
        advanced.isHidden = !shown
        summary.isHidden = shown
    }

    @objc private func chooseFolder() {
        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.directoryURL = URL(fileURLWithPath: Job.expandingTilde(in: folder.stringValue))
        open.beginSheetModal(for: panel) { [weak self] response in
            guard response == .OK, let url = open.url else { return }
            MainActor.assumeIsolated {
                self?.folder.stringValue = Self.abbreviate(url.path)
                self?.update()
            }
        }
    }

    @objc private func cancel() { close() }

    @objc private func commit() {
        guard case .success(let job) = job() else { return }
        do {
            try scheduler.save(job, replacing: original?.name)
            close()
        } catch {
            problem.stringValue = "Could not save the job: \(error.localizedDescription)"
        }
    }

    private func close() {
        panel.sheetParent?.endSheet(panel)
        panel.orderOut(nil)
    }

    // MARK: - Delegates

    func textDidChange(_ notification: Notification) { update() }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        if field === name { nameEdited = true }
        if field === cron {
            let text = cron.stringValue.trimmingCharacters(in: .whitespaces)
            customCron = text == simple.cron ? nil : text
        }
        update()
    }
}
